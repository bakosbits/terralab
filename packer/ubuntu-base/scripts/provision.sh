#!/usr/bin/bash
set -o errexit   # Stop on error
set -o nounset   # Stop if you use an undefined variable

export DEBIAN_FRONTEND=noninteractive

# Ensure required tools are installed
sudo apt-get update
sudo apt-get install -y ca-certificates curl wget gnupg lsb-release

# Add Docker's official GPG key (Ubuntu):
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the Docker repo to Apt sources (Ubuntu):
echo \
"deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | \
sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

# Add HashiCorp repo
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --yes --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(grep -oP '(?<=UBUNTU_CODENAME=).*' /etc/os-release || lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list > /dev/null

# Install cloud-init, cloud-utils
sudo apt-get update
sudo apt-get install -y cloud-init cloud-utils

# Remove the installer account and its sudo rights (Packer connects as root)
if id ubuntu &>/dev/null; then
  sudo pkill -u ubuntu || true
  sudo userdel -r ubuntu || true
fi
sudo rm -f /etc/sudoers.d/90-cloud-init-users /etc/sudoers.d/ubuntu*

# Remove subiquity leftovers that would stop cloud-init applying per-VM config
sudo rm -f /etc/cloud/cloud.cfg.d/99-installer.cfg \
  /etc/cloud/cloud.cfg.d/90-installer-network.cfg \
  /etc/cloud/cloud.cfg.d/subiquity-disable-cloudinit-networking.cfg \
  /etc/netplan/00-installer-config.yaml

# Sanitize
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id
sudo ln -s /etc/machine-id /var/lib/dbus/machine-id
sudo truncate -s 0 /etc/hostname
sudo rm -rf /var/lib/dhcp/dhclient.*

# Clean cloud-init state and disable
sudo cloud-init clean
sudo touch /etc/cloud/cloud-init.disabled

# Cleanup tmp
sudo find /tmp -type f -atime +10 -delete

# Finish
exit 0
