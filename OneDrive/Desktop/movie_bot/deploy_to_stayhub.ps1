# NOTE (2026-11-14): NightFlix/movie_bot moved to its own Oracle VPS 84.8.152.134 (SSH alias: nightflex).
# It used to be co-hosted with the trading bot on 152.67.157.192; that box is now trading-only.
# The old 'stayhub-bot' / 'stayhub-gh' aliases are retired — deploys now target 'nightflex'.
$ErrorActionPreference = "Stop"

Write-Host "Building frontend..."
Push-Location web/frontend
npm install
npm run build
Pop-Location

Write-Host "Packaging movie_bot..."
# Package the necessary files, excluding the large virtual environment and db
tar -czvf movie_bot_deploy_new.tar.gz --exclude=".venv" --exclude="__pycache__" --exclude=".git" --exclude="*.db" --exclude="*.db-shm" --exclude="*.db-wal" --exclude="node_modules" --exclude="dist-electron" --exclude="*.exe" --exclude="*.dll" --exclude="*.pak" --exclude="*.7z" --exclude="*.asar" web/backend web/frontend/dist requirements.txt movie_bot.py serviceAccountKey.json Senpwai

Write-Host "Uploading to nightflex (84.8.152.134)..."
scp movie_bot_deploy_new.tar.gz nightflex:~

if ($LASTEXITCODE -ne 0) {
    Write-Host "Failed to upload. Please try running this script again."
    exit $LASTEXITCODE
}

Write-Host "Connecting to nightflex to set up and start the bot..."
$remote_commands = @"
mkdir -p ~/movie_bot
tar -xzf movie_bot_deploy_new.tar.gz -C ~/movie_bot
cd ~/movie_bot

# Install system dependencies
sudo apt-get update
sudo apt-get install -y aria2

# Setup python virtual environment
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# Create systemd service
sudo bash -c 'cat <<EOF > /etc/systemd/system/movie_bot.service
[Unit]
Description=Movie Bot Backend
After=network.target

[Service]
User=ubuntu
WorkingDirectory=/home/ubuntu/movie_bot
ExecStart=/home/ubuntu/movie_bot/.venv/bin/python web/backend/api.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF'

sudo systemctl daemon-reload
sudo systemctl enable movie_bot
sudo systemctl restart movie_bot

echo `"Movie Bot deployed and started successfully!`"
"@

ssh nightflex $remote_commands

Write-Host "Deployment script finished."
