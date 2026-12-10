Nginx Web Service Guide
1. Overview
This server uses Nginx as a web server and reverse proxy. Nginx provides HTTP/HTTPS services for internal and external clients, supports TLS encryption, and may act as a reverse proxy for backend applications.

2. Configuration Files Included
File			Purpose
nginx.conf		Main Nginx configuration
default.conf		Server block configuration
reverse-proxy.conf	Reverse proxy configuration (if used)
3. Installation
sudo apt update
sudo apt install nginx -y
Enable service:

sudo systemctl enable nginx
sudo systemctl start nginx
4. Configuration Architecture
Server Blocks
Nginx server blocks define virtual hosts and listening ports.

Reverse Proxy
Example:

location / {
    proxy_pass http://127.0.0.1:3000;
}
TLS Support
HTTPS is provided using TLS certificates.

Ports used:

TCP 80 (HTTP)
TCP 443 (HTTPS)
5. Recovery & Deployment Steps
sudo cp *.conf /etc/nginx/sites-available/
*sudo nginx -t

sudo systemctl restart nginx
6. Verification & Troubleshooting
Verify service:

systemctl status nginx
Verify configuration:

bash sudo nginx -t

Check listening ports:

*s -tulpn | grep nginx
Test website:

curl http://localhost
View logs:

journalctl -u nginx
