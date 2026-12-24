#!/usr/bin/env bash
set -e

APP_DIR="/var/www/laravel-app"
DB_NAME="laravel_db"
DB_USER="laravel_user"
DB_PASS=$(openssl rand -base64 16 | tr -dc 'a-zA-Z0-9' | head -c 16)
CURRENT_USER=$(whoami)

echo ">>> 1. Updating system packages and installing prerequisites..."
sudo apt-get update -y
sudo apt-get install -y curl git unzip zip acl openssl software-properties-common ca-certificates lsb-release

echo ">>> 2. Installing Nginx, PHP 8.3-FPM, PostgreSQL, and required extensions..."
sudo apt-get install -y nginx postgresql postgresql-contrib \
    php8.3 php8.3-cli php8.3-common php8.3-fpm \
    php8.3-pgsql php8.3-sqlite3 php8.3-xml php8.3-curl php8.3-gd \
    php8.3-mbstring php8.3-zip php8.3-bcmath php8.3-intl php8.3-tokenizer

echo ">>> 3. Installing Composer..."
if ! command -v composer &> /dev/null; then
    curl -sS https://getcomposer.org | php
    sudo mv composer.phar /usr/local/bin/composer
    sudo chmod +x /usr/local/bin/composer
fi

echo ">>> 4. Installing Node.js (v22 LTS) and NPM..."
if ! command -v node &> /dev/null; then
    curl -fsSL https://nodesource.com | sudo -E bash -
    sudo apt-get install -y nodejs
fi

echo ">>> 5. Configuring PostgreSQL database and user..."
sudo systemctl enable --now postgresql
sudo -u postgres psql -c "DROP DATABASE IF EXISTS ${DB_NAME};"
sudo -u postgres psql -c "DROP USER IF EXISTS ${DB_USER};"
sudo -u postgres psql -c "CREATE USER ${DB_USER} WITH PASSWORD '${DB_PASS}';"
sudo -u postgres psql -c "CREATE DATABASE ${DB_NAME} OWNER ${DB_USER};"
sudo -u postgres psql -c "GRANT ALL PRIVILEGES ON DATABASE ${DB_NAME} TO ${DB_USER};"

echo ">>> 6. Preparing project directory ($APP_DIR) with ACL permissions..."
if [ -d "$APP_DIR" ]; then
    echo "Backing up existing $APP_DIR directory..."
    sudo mv "$APP_DIR" "${APP_DIR}_backup_$(date +%s)"
fi

sudo mkdir -p "$APP_DIR"
sudo chown -R "$CURRENT_USER":www-data "$APP_DIR"
sudo chmod -R 775 "$APP_DIR"
sudo setfacl -R -m u:"$CURRENT_USER":rwx -m u:www-data:rwx "$APP_DIR"
sudo setfacl -dR -m u:"$CURRENT_USER":rwx -m u:www-data:rwx "$APP_DIR"

echo ">>> 7. Installing Laravel demo project..."
composer create-project laravel/laravel "$APP_DIR" --no-interaction

cd "$APP_DIR"

echo ">>> 8. Configuring .env for PostgreSQL and building assets..."
sed -i "s/^DB_CONNECTION=.*/DB_CONNECTION=pgsql/" .env
sed -i "s/^# DB_HOST=.*/DB_HOST=127.0.0.1/" .env
sed -i "s/^# DB_PORT=.*/DB_PORT=5432/" .env
sed -i "s/^# DB_DATABASE=.*/DB_DATABASE=${DB_NAME}/" .env
sed -i "s/^# DB_USERNAME=.*/DB_USERNAME=${DB_USER}/" .env
sed -i "s/^# DB_PASSWORD=.*/DB_PASSWORD=${DB_PASS}/" .env

php artisan migrate --force
npm install
npm run build

echo ">>> 9. Configuring Nginx virtual host..."
sudo tee /etc/nginx/sites-available/laravel-app > /dev/null <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root ${APP_DIR}/public;

    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";

    index index.php;
    charset utf-8;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    error_page 404 /index.php;

    location ~ \.php$ {
        fastcgi_pass unix:/var/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_hide_header X-Powered-By;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }
}
EOF

sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -sf /etc/nginx/sites-available/laravel-app /etc/nginx/sites-enabled/laravel-app
sudo nginx -t
sudo systemctl enable --now php8.3-fpm nginx
sudo systemctl reload php8.3-fpm nginx

echo ">>> 10. Configuring firewall (UFW) if active..."
if sudo ufw status | grep -q "Status: active"; then
    sudo ufw allow 'Nginx Full'
fi

SERVER_IP=$(curl -s -4 ifconfig.me || hostname -I | awk '{print $1}')

echo "=================================================================="
echo " Nginx + PHP 8.3 + PostgreSQL + Laravel Setup Complete!"
echo "=================================================================="
echo " Web URL           : http://${SERVER_IP}"
echo " Project Path      : ${APP_DIR}"
echo " Nginx Config      : /etc/nginx/sites-available/laravel-app"
echo "------------------------------------------------------------------"
echo " PostgreSQL Host   : 127.0.0.1 (Port: 5432)"
echo " Database Name     : ${DB_NAME}"
echo " Database User     : ${DB_USER}"
echo " Database Password : ${DB_PASS}"
echo "=================================================================="
