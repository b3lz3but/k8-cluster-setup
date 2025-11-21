#!/bin/bash

# Kubernetes Certificate Management Script for All Linux Distros
# This script generates, renews, verifies, and backs up Kubernetes certificates for your cluster nodes interactively.
# Version: 2.0
# Last Updated: 2025

set -euo pipefail  # Exit on error, undefined variables, and pipe failures

# Variables
date=$(date +"%Y-%m-%d %H:%M:%S")
cfg_dir="/etc/kubernetes/pki"
etcd_dir="/etc/kubernetes/pki/etcd"
log_file="/var/log/k8s_cert_management.log"
backup_dir="/etc/kubernetes/pki/backup"
expiration_warning_days=30
retention_days=90
config_file="/etc/k8s_cert_script.conf"

# Initialize current_context only when needed (lazy evaluation)
get_current_context() {
    if command -v kubectl &> /dev/null && kubectl config current-context &> /dev/null; then
        kubectl config current-context
    else
        echo "unknown"
    fi
}

# Function to log messages to the console and log file
log() {
    echo "[$(date +"%Y-%m-%d %H:%M:%S")] $1" | tee -a "$log_file"
}

# Function to detect the package manager and install packages
install_packages() {
    if [ -f /etc/debian_version ]; then
        # Debian/Ubuntu
        apt-get update -qq
        for package in "$@"; do
            if ! dpkg -l 2>/dev/null | grep -qw "$package"; then
                log "Installing $package..."
                apt-get install -y "$package" || log "WARNING: Failed to install $package"
            else
                log "$package is already installed. Skipping."
            fi
        done
    elif [ -f /etc/redhat-release ]; then
        # RedHat/CentOS/Fedora - use dnf for modern systems, fall back to yum
        if command -v dnf &> /dev/null; then
            dnf install -y "$@" || log "WARNING: Failed to install packages"
        elif command -v yum &> /dev/null; then
            yum install -y "$@" || log "WARNING: Failed to install packages"
        else
            log "ERROR: Neither dnf nor yum found. Cannot install packages."
            exit 1
        fi
    elif [ -f /etc/arch-release ]; then
        # Arch Linux
        pacman -Sy --noconfirm "$@" || log "WARNING: Failed to install packages"
    elif [ -f /etc/SUSE-release ] || [ -f /etc/SuSE-release ]; then
        # SUSE/openSUSE
        zypper install -y "$@" || log "WARNING: Failed to install packages"
    else
        log "WARNING: Unsupported Linux distribution. Please install the required packages manually."
        log "Required packages: $*"
        return 1
    fi
}

# Function to load configuration from file
load_config() {
    # Load configuration values if the config file exists
    if [ -f "$config_file" ]; then
        source "$config_file"
        log "Configuration loaded from $config_file."
    else
        log "Configuration file $config_file not found. Using default values."
    fi
}

# Function to create a backup of current certificates
backup_certs() {
    log "Creating a backup of current certificates..."

    # Validate that certificate directories exist
    if [ ! -d "$cfg_dir" ]; then
        log "ERROR: Certificate directory $cfg_dir does not exist. Cannot backup."
        exit 1
    fi

    backup_path="$backup_dir/$(date +%Y%m%d_%H%M%S)"
    mkdir -p "$backup_path"

    # Fix: Quote variable to handle spaces and special characters
    if rsync -a "$cfg_dir/" "$backup_path/"; then
        log "Backup completed successfully. Certificates saved in $backup_path"
        # Set proper permissions
        chmod 700 "$backup_path"
    else
        log "ERROR: Failed to create a backup of certificates. Exiting..."
        exit 1
    fi
}

# Function to clean up old backups
cleanup_old_backups() {
    log "Cleaning up backups older than $retention_days days..."
    # Prompt user for confirmation, timeout after 30 seconds
    read -t 30 -p "Are you sure you want to delete backups older than $retention_days days? [y/N]: " confirm
    if [[ $? -ne 0 ]]; then
        log "Cleanup prompt timed out. No backups were deleted."
        return
    fi
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        # Dry-run to show what would be deleted
        log "The following backups would be deleted:"
        find "$backup_dir" -type d -mtime +$retention_days -print
        read -t 30 -p "Proceed with deletion? [y/N]: " confirm_delete
        if [[ "$confirm_delete" =~ ^[Yy]$ ]]; then
            # Find and delete old backups, and log any errors
            if find "$backup_dir" -type d -mtime +$retention_days -exec rm -rf {} +; then
                log "Old backups cleaned up successfully."
            else
                log "ERROR: Failed to clean up old backups. Check for permission issues or missing directories."
            fi
        else
            log "Cleanup of old backups canceled by user after dry-run."
        fi
    else
        log "Cleanup of old backups canceled by user."
    fi
}

# Function to generate new certificates
generate_certs() {
    log "Starting certificate generation..."
    certificates=(
        "all"
        "etcd-ca"
        "etcd-server"
        "etcd-peer"
        "etcd-healthcheck-client"
        "apiserver-etcd-client"
        "front-proxy-ca"
        "front-proxy-client"
        "sa"
        "apiserver-kubelet-client"
        "kube-controller-manager"
        "kube-scheduler"
        "admin"
    )

    # Check if kubeadm-config.yaml exists
    if [ ! -f kubeadm-config.yaml ]; then
        log "ERROR: kubeadm-config.yaml not found. Exiting certificate generation."
        exit 1
    fi

    # Loop through each certificate type and generate it
    for cert in "${certificates[@]}"; do
        kubeadm init phase certs $cert --config kubeadm-config.yaml || {
            log "ERROR: Failed to generate certificate for $cert."
            exit 1
        }
    done
    log "Certificate generation completed successfully."
}

# Function to renew certificates
renew_certs() {
    log "Starting certificate renewal..."
    certificates=(
        "all"
        "etcd-server"
        "etcd-peer"
        "etcd-healthcheck-client"
        "apiserver-etcd-client"
        "front-proxy-client"
        "apiserver-kubelet-client"
        "kube-controller-manager"
        "kube-scheduler"
        "admin"
    )

    # Loop through each certificate type and renew it
    for cert in "${certificates[@]}"; do
        kubeadm certs renew $cert || {
            log "ERROR: Failed to renew certificate for $cert."
            exit 1
        }
    done
    log "Certificate renewal completed successfully."
}

# Function to verify certificate expiration dates
verify_certs() {
    log "Verifying certificate expiration dates..."

    # Validate certificate directories exist
    if [ ! -d "$cfg_dir" ] || [ ! -d "$etcd_dir" ]; then
        log "ERROR: Certificate directories do not exist."
        return 1
    fi

    # Loop through each certificate and check its expiration date
    for cert in "$cfg_dir"/*.crt "$etcd_dir"/*.crt; do
        # Skip if no certificates found
        [ -f "$cert" ] || continue

        if ! expiration_date=$(openssl x509 -noout -enddate -in "$cert" 2>/dev/null | cut -d'=' -f2); then
            log "ERROR: Failed to read certificate: $(basename "$cert")"
            continue
        fi

        expiration_epoch=$(date -d "$expiration_date" +%s 2>/dev/null || echo "0")
        current_epoch=$(date +%s)
        days_until_expiration=$(( (expiration_epoch - current_epoch) / 86400 ))

        log "Certificate: $(basename "$cert") expires on $expiration_date (in $days_until_expiration days)"

        # Warn if the certificate is expiring soon
        if [ "$days_until_expiration" -le "$expiration_warning_days" ]; then
            log "WARNING: Certificate $(basename "$cert") expires in $days_until_expiration days. Consider renewing it soon."
            send_notification "WARNING: Certificate $(basename "$cert") expires in $days_until_expiration days."
        fi
    done
}

# Function to check certificate health
check_cert_health() {
    log "Checking certificate health..."

    # Validate certificate directories exist
    if [ ! -d "$cfg_dir" ] || [ ! -d "$etcd_dir" ]; then
        log "ERROR: Certificate directories do not exist."
        return 1
    fi

    # Loop through each certificate and validate it
    for cert in "$cfg_dir"/*.crt "$etcd_dir"/*.crt; do
        # Skip if no certificates found
        [ -f "$cert" ] || continue

        if ! openssl x509 -noout -text -in "$cert" 2>> "$log_file"; then
            log "ERROR: Certificate $(basename "$cert") is not valid."
            send_notification "ERROR: Certificate $(basename "$cert") is not valid."
        else
            log "Certificate $(basename "$cert") is valid."
        fi
    done
    log "Certificate health check completed."
}

# Function to send notifications (extensible for multiple channels)
send_notification() {
    message="$1"

    # Email notification (only if mail command is available)
    if command -v mail &> /dev/null; then
        echo "$message" | mail -s "Kubernetes Certificate Alert" admin@example.com 2>/dev/null || \
            log "WARNING: Failed to send email notification"
    else
        log "INFO: mail command not available, skipping email notification"
    fi

    # Slack notification (example integration)
    if [ -n "${SLACK_WEBHOOK_URL:-}" ]; then
        curl -X POST -H 'Content-type: application/json' \
            --data "{\"text\": \"$message\"}" \
            "$SLACK_WEBHOOK_URL" &> /dev/null || \
            log "WARNING: Failed to send Slack notification"
    fi

    # Microsoft Teams notification (example integration)
    if [ -n "${TEAMS_WEBHOOK_URL:-}" ]; then
        curl -H 'Content-Type: application/json' \
            -d "{\"text\": \"$message\"}" \
            "$TEAMS_WEBHOOK_URL" &> /dev/null || \
            log "WARNING: Failed to send Teams notification"
    fi
}

# Function to display detailed certificate information
detailed_cert_info() {
    log "Displaying detailed certificate information..."

    # Validate certificate directories exist
    if [ ! -d "$cfg_dir" ] || [ ! -d "$etcd_dir" ]; then
        log "ERROR: Certificate directories do not exist."
        return 1
    fi

    # Loop through each certificate and display detailed information
    for cert in "$cfg_dir"/*.crt "$etcd_dir"/*.crt; do
        # Skip if no certificates found
        [ -f "$cert" ] || continue

        if ! openssl x509 -in "$cert" -text -noout 2>> "$log_file"; then
            log "ERROR: Failed to parse certificate: $(basename "$cert"). Check log file for details."
        else
            log "Details for certificate: $(basename "$cert")"
            openssl x509 -in "$cert" -text -noout | tee -a "$log_file"
        fi
    done
    log "Detailed certificate information displayed."
}

# Function to check if required commands are available
check_dependencies() {
    local required_dependencies=("kubectl" "kubeadm" "openssl" "rsync" "curl")
    local optional_dependencies=("mail")
    local missing_required=()

    # Check required dependencies
    for cmd in "${required_dependencies[@]}"; do
        if ! command -v "$cmd" &> /dev/null; then
            missing_required+=("$cmd")
        fi
    done

    if [ ${#missing_required[@]} -gt 0 ]; then
        log "ERROR: Required dependencies missing: ${missing_required[*]}"
        log "Please install them and try again."
        exit 1
    fi

    # Check optional dependencies
    for cmd in "${optional_dependencies[@]}"; do
        if ! command -v "$cmd" &> /dev/null; then
            log "INFO: Optional dependency '$cmd' not found. Some features may be unavailable."
        fi
    done

    log "All required dependencies are available."
}

# Function to display an interactive menu
interactive_menu() {
    while true; do
        # Get current context (lazy evaluation)
        local current_context
        current_context=$(get_current_context)

        # Display menu options to the user
        echo -e "\nKubernetes Certificate Management Script"
        echo "--------------------------------------"
        echo "Current Kubernetes Context: $current_context"
        echo "--------------------------------------"
        echo "1) Generate new certificates"
        echo "2) Renew existing certificates"
        echo "3) Verify certificate expiration dates"
        echo "4) Backup current certificates"
        echo "5) Check certificate health"
        echo "6) Display detailed certificate information"
        echo "7) Clean up old backups"
        echo "8) Exit"
        echo "--------------------------------------"
        read -p "Please enter your choice [1-8]: " choice

        # Validate input
        if ! [[ "$choice" =~ ^[1-8]$ ]]; then
            echo "Invalid choice, please enter a number between 1 and 8."
            continue
        fi

        # Execute the selected action
        case "$choice" in
            1)
                backup_certs
                generate_certs
                ;;
            2)
                backup_certs
                renew_certs
                ;;
            3)
                verify_certs
                ;;
            4)
                backup_certs
                ;;
            5)
                check_cert_health
                ;;
            6)
                detailed_cert_info
                ;;
            7)
                cleanup_old_backups
                ;;
            8)
                log "Exiting script. Goodbye!"
                exit 0
                ;;
        esac
    done
}

# Check for root privileges
if [[ $EUID -ne 0 ]]; then
    log "This script must be run as root. Exiting..."
    exit 1
fi

# Check for required dependencies
check_dependencies

# Load configuration from file
load_config

# Install required packages if they are not already installed
required_packages=("kubeadm" "kubectl" "openssl" "rsync" "mail" "curl")
install_packages "${required_packages[@]}"

# Main script logic
if [ $# -eq 0 ]; then
    interactive_menu
else
    # Execute the requested command based on command-line arguments
    case "$1" in
        generate)
            backup_certs
            generate_certs
            ;;
        renew)
            backup_certs
            renew_certs
            ;;
        verify)
            verify_certs
            ;;
        backup)
            backup_certs
            ;;
        check-health)
            check_cert_health
            ;;
        detailed-info)
            detailed_cert_info
            ;;
        cleanup-old-backups)
            cleanup_old_backups
            ;;
        *)
            log "Invalid option provided. Please use the interactive menu or a valid command."
            ;;
    esac
fi
