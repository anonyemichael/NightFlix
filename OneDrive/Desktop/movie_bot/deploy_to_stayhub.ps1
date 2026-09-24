$ErrorActionPreference = "Stop"

Write-Host "Building frontend..."
Push-Location web/frontend
npm install
npm run build
Pop-Location

Write-Host "Packaging movie_bot..."
# Package the necessary files, excluding the large virtual environment and db
tar -czvf movie_bot_deploy_new.tar.gz --exclude=".venv" --exclude="__pycache__" --exclude=".git" --exclude="*.db" --exclude="*.db-shm" --exclude="*.db-wal" --exclude="node_modules" --exclude="dist-electron" --exclude="*.exe" --exclude="*.dll" --exclude="*.pak" --exclude="*.7z" --exclude="*.asar" web/backend web/frontend/dist requirements.txt movie_bot.py serviceAccountKey.json Senpwai

Write-Host "Uploading to stayhub-bot..."
scp movie_bot_deploy_new.tar.gz stayhub-bot:~

if ($LASTEXITCODE -ne 0) {
    Write-Host "Failed to upload. Please try running this script again."
    exit $LASTEXITCODE
}

Write-Host "Connecting to stayhub-bot to set up and start the bot..."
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

ssh stayhub-bot $remote_commands

Write-Host "Deployment script finished."
