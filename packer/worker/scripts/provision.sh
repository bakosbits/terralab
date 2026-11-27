#!/usr/bin/bash
set -o errexit   # Stop on error
set -o nounset   # Stop if you use an undefined variable

export DEBIAN_FRONTEND=noninteractive

# Install docker, nomad, consul, and storage clients
sudo apt-get update
sudo apt-get upgrade -y
sudo apt-get install -y consul nomad docker-ce docker-ce-cli containerd.io nfs-common ceph-common

# Configure consul and nomad
sudo rm -rf /etc/consul.d/* /etc/nomad.d/*
sudo systemctl disable consul nomad

# Configure ceph
sudo mkdir -p /etc/ceph
sudo cp -r /tmp/configs/ceph/* /etc/ceph/
sudo chown -R root:root /etc/ceph
sudo chmod 644 /etc/ceph/*.conf || true
sudo chmod 600 /etc/ceph/*.keyring || true

# Ensure Docker starts only after remote filesystems (Ceph/NFS) are mounted
sudo mkdir -p /etc/systemd/system/docker.service.d
sudo tee /etc/systemd/system/docker.service.d/wait-for-ceph.conf > /dev/null << 'EOF'
[Unit]
Requires=remote-fs.target
After=remote-fs.target
EOF
sudo systemctl daemon-reload


# Disable root login locally and over SSH
sudo /usr/bin/passwd -l root
sudo sed -i 's/^#*PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
echo "PermitRootLogin no" | sudo tee /etc/ssh/sshd_config.d/99-disable-root.conf > /dev/null

# Sanitize
sudo truncate -s 0 /etc/hostname
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id
sudo ln -s /etc/machine-id /var/lib/dbus/machine-id
sudo rm -f /etc/ssh/ssh_host_*

# Clean cloud-init state and re-enable for first VM boot
sudo cloud-init clean --logs
sudo rm -f /etc/cloud/cloud-init.disabled

# Disable systemd-resolved
sudo cp --remove-destination /run/systemd/resolve/resolv.conf /etc/resolv.conf   # real file, replaces the symlink
sudo systemctl disable --now systemd-resolved
sudo systemctl mask systemd-resolved
sudo rm -f /etc/resolv.conf


# Cleanup staging files, apt cache, and tmp
sudo rm -rf /tmp/configs
sudo apt-get autoremove -y
sudo apt-get clean
sudo find /tmp -mindepth 1 -atime +10 -delete

# Finish
exit 0
