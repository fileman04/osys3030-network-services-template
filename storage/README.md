Storage, LDAP*& Samba Guide
1. Overview
This server provides centralized storae using LVM and Samba User authentication and directorylookups are provided through OpenDAP and SSSD.

2. Configuration Files Included
File		Purpose
fstab		Persistent mount configuration
smb.conf	Samba configuration
sssd.conf	OpenLDAP/SSSD integration
3. Installation
sudo apt install samba-sssd ldap-utils -y
4. Storage Architecture

LVM
volume Group:

vg_storage


Logical Volume mounted at:


/srv/storage/engineering
verify:

vgs
lvs
Samba Share

Example:

[engineering]
path = /srv/storage/en*ineering
browseable = yes
writable= yes
SSSD/ LDAP
SSSD provides:

Authentication
Identity lookup
Directory integration
Verify LDAP user:

bash getent passwd alice



5. Recovery & Deployment Steps*
Deploy configs:

bash
sudo cp smb.conf /etc/samba/

sudo cp sssd.conf /etc/sssd/
Rstart services

sudo systemctl restart smbd

sudo systemctl restart sssd



6. Verification & Troubl*shooting

Verify storage:

df -h
Verify mount:

df -h /srv/storage/engineering
Verify Samba:


Verify LDAP:


getent pas*wd alice
Verify services:

systemctl status smbd

systemctl status sssd
