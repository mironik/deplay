#!/bin/bash
# setup-webui-cm4.sh
# Pokreni OVAJ skript na CM4 da instaliraš sve automatski

set -e  # Stop on error

echo "=========================================="
echo "🛠️  CM4 WEB UI SETUP"
echo "=========================================="

# ---------- KONFIGURACIJA ----------
WEBUI_DIR="$HOME/deploy-webui"
WEBUI_PORT="3001"
CM4_IP=$(hostname -I | awk '{print $1}')
USER=$(whoami)

# ---------- 1. INSTALACIJA OS NOVNIH PAKETA ----------
echo "1. 🔄 Ažuriram sistem i instaliram pakete..."
sudo apt-get update
sudo apt-get upgrade -y

# Osnovni paketi
sudo apt-get install -y \
    curl \
    git \
    build-essential \
    rsync \
    openssh-client \
    nginx \
    ufw \
    screen \
    htop \
    neofetch

# ---------- 2. NODE.JS INSTALACIJA ----------
echo "2. 📦 Instaliram Node.js 18.x..."
if ! command -v node &> /dev/null; then
    curl -fsSL https://deb.nodesource.com/setup_18.x | sudo -E bash -
    sudo apt-get install -y nodejs npm
    
    # Provera
    echo "Node.js verzija: $(node --version)"
    echo "NPM verzija: $(npm --version)"
else
    echo "✓ Node.js već instaliran: $(node --version)"
fi

# ---------- 3. KREIRANJE DIREKTORIJUMA ----------
echo "3. 📁 Kreiram direktorijume..."
mkdir -p "$WEBUI_DIR"
mkdir -p "$WEBUI_DIR/public"
mkdir -p "$HOME/.direct-deploy"
mkdir -p "$HOME/deploy-logs"

cd "$WEBUI_DIR"

# ---------- 4. KREIRANJE PAKETA ----------
echo "4. 📝 Kreiram package.json..."

cat > package.json << 'EOF'
{
  "name": "deploy-webui",
  "version": "1.0.0",
  "description": "Web UI for CM4 deployment to VPS",
  "main": "webui-server.js",
  "scripts": {
    "start": "node webui-server.js",
    "dev": "nodemon webui-server.js",
    "setup": "chmod +x direct-deploy.sh && npm install"
  },
  "dependencies": {
    "express": "^4.18.2",
    "ws": "^8.14.2",
    "chokidar": "^3.5.3",
    "cors": "^2.8.5",
    "basic-auth": "^2.0.1"
  },
  "devDependencies": {
    "nodemon": "^3.0.1"
  }
}
EOF

# ---------- 5. WEB UI SERVER ----------
echo "5. 🚀 Kreiram Web UI server..."

cat > webui-server.js << 'EOF'
// WEB UI SERVER ZA CM4 DEPLOYMENT
const express = require('express');
const { exec } = require('child_process');
const fs = require('fs');
const path = require('path');
const WebSocket = require('ws');
const basicAuth = require('basic-auth');

const app = express();
const PORT = 3001;
const LOG_FILE = path.join(process.env.HOME, 'deploy-logs/webui.log');

// Basic Auth (promenite username/password!)
const AUTH_USER = 'admin';
const AUTH_PASS = 'cm4deploy';

const authMiddleware = (req, res, next) => {
    const user = basicAuth(req);
    
    if (!user || user.name !== AUTH_USER || user.pass !== AUTH_PASS) {
        res.set('WWW-Authenticate', 'Basic realm="CM4 Deployment"');
        return res.status(401).send('Authentication required');
    }
    next();
};

// Middleware
app.use(express.json());
app.use(express.static('public'));
app.use(authMiddleware); // Uklonite ovu liniju ako ne želite autentifikaciju

// API Routes
app.get('/api/status', (req, res) => {
    res.json({
        status: 'online',
        cm4_ip: require('os').networkInterfaces().eth0?.[0]?.address || 'N/A',
        time: new Date().toISOString(),
        platform: require('os').platform(),
        uptime: require('os').uptime()
    });
});

app.post('/api/deploy', (req, res) => {
    const { type } = req.body;
    
    let command;
    switch(type) {
        case 'full': command = './direct-deploy.sh --deploy'; break;
        case 'sync': command = './direct-deploy.sh --sync'; break;
        case 'restart': command = './direct-deploy.sh --restart'; break;
        default: command = './direct-deploy.sh --deploy';
    }
    
    exec(command, { cwd: process.cwd() }, (error, stdout, stderr) => {
        res.json({
            success: !error,
            output: stdout || stderr,
            error: error ? error.message : null
        });
    });
});

app.get('/api/logs', (req, res) => {
    if (fs.existsSync(LOG_FILE)) {
        const logs = fs.readFileSync(LOG_FILE, 'utf8');
        res.json({ logs: logs.split('\n').slice(-100).join('\n') });
    } else {
        res.json({ logs: 'No logs yet' });
    }
});

// WebSocket za real-time logove
const wss = new WebSocket.Server({ noServer: true });

wss.on('connection', (ws) => {
    ws.send(JSON.stringify({ type: 'connected', message: 'WebSocket connected' }));
    
    // Pregled fajlova svakih 5 sekundi
    const interval = setInterval(() => {
        exec('ls -la ~/projects/', (error, stdout) => {
            if (!error) {
                ws.send(JSON.stringify({ type: 'files', data: stdout }));
            }
        });
    }, 5000);
    
    ws.on('close', () => clearInterval(interval));
});

// HTTP server
const server = app.listen(PORT, '0.0.0.0', () => {
    console.log(`✅ Web UI pokrenut na: http://0.0.0.0:${PORT}`);
    console.log(`🌐 Pristup iz browsera: http://${require('os').networkInterfaces().eth0?.[0]?.address || 'localhost'}:${PORT}`);
    console.log(`🔐 Login: ${AUTH_USER} / ${AUTH_PASS}`);
    
    // Pokreni browser ako je GUI dostupan
    if (process.env.DISPLAY) {
        exec(`xdg-open http://localhost:${PORT} &`);
    }
});

// Attach WebSocket
server.on('upgrade', (request, socket, head) => {
    wss.handleUpgrade(request, socket, head, (ws) => {
        wss.emit('connection', ws, request);
    });
});
EOF

# ---------- 6. FRONTEND (HTML) ----------
echo "6. 🎨 Kreiram web interfejs..."

cat > public/index.html << 'EOF'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>CM4 Deployment Control</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body { 
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            min-height: 100vh;
            padding: 20px;
        }
        .container {
            max-width: 1000px;
            margin: 0 auto;
            background: white;
            border-radius: 20px;
            padding: 30px;
            box-shadow: 0 20px 60px rgba(0,0,0,0.3);
        }
        header {
            text-align: center;
            margin-bottom: 40px;
        }
        h1 {
            color: #333;
            font-size: 2.5em;
            margin-bottom: 10px;
        }
        .subtitle {
            color: #666;
            font-size: 1.1em;
        }
        .status-bar {
            background: #f8f9fa;
            padding: 15px;
            border-radius: 10px;
            margin-bottom: 30px;
            display: flex;
            justify-content: space-between;
            align-items: center;
        }
        .status-item {
            display: flex;
            align-items: center;
            gap: 10px;
        }
        .status-dot {
            width: 12px;
            height: 12px;
            border-radius: 50%;
            background: #28a745;
        }
        .status-dot.offline { background: #dc3545; }
        .btn-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 20px;
            margin-bottom: 40px;
        }
        .btn {
            padding: 20px;
            border: none;
            border-radius: 10px;
            font-size: 16px;
            font-weight: 600;
            cursor: pointer;
            transition: all 0.3s;
            display: flex;
            flex-direction: column;
            align-items: center;
            gap: 10px;
        }
        .btn:hover {
            transform: translateY(-3px);
            box-shadow: 0 10px 20px rgba(0,0,0,0.1);
        }
        .btn-primary {
            background: #007bff;
            color: white;
        }
        .btn-success {
            background: #28a745;
            color: white;
        }
        .btn-warning {
            background: #ffc107;
            color: black;
        }
        .btn-danger {
            background: #dc3545;
            color: white;
        }
        .btn i {
            font-size: 24px;
        }
        .log-container {
            background: #1e1e1e;
            color: #00ff00;
            padding: 20px;
            border-radius: 10px;
            font-family: 'Courier New', monospace;
            height: 300px;
            overflow-y: auto;
            margin-top: 20px;
            font-size: 14px;
            line-height: 1.5;
        }
        .connection-info {
            background: #e9ecef;
            padding: 15px;
            border-radius: 10px;
            margin-top: 20px;
            font-family: monospace;
            font-size: 14px;
        }
        .quick-commands {
            margin-top: 30px;
        }
        .command-input {
            width: 100%;
            padding: 10px;
            border: 2px solid #dee2e6;
            border-radius: 5px;
            font-family: monospace;
            margin-bottom: 10px;
        }
        footer {
            text-align: center;
            margin-top: 40px;
            color: #666;
            font-size: 0.9em;
        }
        @media (max-width: 768px) {
            .container { padding: 15px; }
            .btn-grid { grid-template-columns: 1fr; }
        }
    </style>
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.4.0/css/all.min.css">
</head>
<body>
    <div class="container">
        <header>
            <h1><i class="fas fa-server"></i> CM4 Deployment Control</h1>
            <p class="subtitle">Control your deployments from any browser</p>
        </header>
        
        <div class="status-bar">
            <div class="status-item">
                <div class="status-dot" id="status-dot"></div>
                <span id="status-text">Connecting...</span>
            </div>
            <div id="ip-display">IP: Loading...</div>
            <div id="time-display">Time: --:--:--</div>
        </div>
        
        <div class="btn-grid">
            <button class="btn btn-primary" onclick="startDeploy('full')">
                <i class="fas fa-rocket"></i>
                <span>Full Deploy</span>
                <small>Sync + Install + Restart</small>
            </button>
            
            <button class="btn btn-success" onclick="startDeploy('sync')">
                <i class="fas fa-sync-alt"></i>
                <span>Sync Files</span>
                <small>Only copy files</small>
            </button>
            
            <button class="btn btn-warning" onclick="startDeploy('restart')">
                <i class="fas fa-redo"></i>
                <span>Restart App</span>
                <small>Restart on VPS</small>
            </button>
            
            <button class="btn btn-danger" onclick="showLogs()">
                <i class="fas fa-terminal"></i>
                <span>View Logs</span>
                <small>Deployment logs</small>
            </button>
        </div>
        
        <div class="quick-commands">
            <h3><i class="fas fa-terminal"></i> Quick Command</h3>
            <input type="text" class="command-input" placeholder="Enter command (e.g., ls -la, pwd)" 
                   id="command-input">
            <button class="btn" onclick="runCommand()" style="width: 100%;">
                <i class="fas fa-play"></i> Execute Command
            </button>
            <div class="log-container" id="command-output"></div>
        </div>
        
        <div class="connection-info">
            <h4><i class="fas fa-network-wired"></i> Connection Info</h4>
            <div id="connection-details">Loading connection details...</div>
        </div>
        
        <div class="log-container" id="log-output" style="display: none;">
            Loading logs...
        </div>
        
        <footer>
            <p>CM4 Deployment UI v1.0 | Access from: http://<span id="current-ip">${CM4_IP}</span>:3001</p>
            <p>Username: admin | Password: cm4deploy</p>
        </footer>
    </div>
    
    <script>
        let ws = null;
        const cm4IP = window.location.hostname || '${CM4_IP}';
        
        // Status check
        async function checkStatus() {
            try {
                const res = await fetch('/api/status');
                const data = await res.json();
                
                document.getElementById('status-dot').className = 'status-dot';
                document.getElementById('status-text').textContent = 'Online';
                document.getElementById('ip-display').textContent = `IP: ${data.cm4_ip}`;
                document.getElementById('current-ip').textContent = data.cm4_ip || cm4IP;
                
                updateTime();
                setInterval(updateTime, 1000);
                
            } catch (error) {
                document.getElementById('status-dot').className = 'status-dot offline';
                document.getElementById('status-text').textContent = 'Offline';
            }
        }
        
        function updateTime() {
            const now = new Date();
            document.getElementById('time-display').textContent = 
                `Time: ${now.toLocaleTimeString()}`;
        }
        
        // Deploy functions
        async function startDeploy(type) {
            const btn = event.target;
            const original = btn.innerHTML;
            
            btn.innerHTML = '<i class="fas fa-spinner fa-spin"></i> Deploying...';
            btn.disabled = true;
            
            try {
                const res = await fetch('/api/deploy', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ type: type })
                });
                
                const data = await res.json();
                
                alert(data.success ? '✅ Deployment started!' : '❌ Deployment failed');
                
                if (data.output) {
                    document.getElementById('command-output').textContent = data.output;
                }
                
            } catch (error) {
                alert('❌ Error: ' + error.message);
            } finally {
                btn.innerHTML = original;
                btn.disabled = false;
            }
        }
        
        // Logs
        async function showLogs() {
            const logDiv = document.getElementById('log-output');
            logDiv.style.display = 'block';
            
            const res = await fetch('/api/logs');
            const data = await res.json();
            
            logDiv.textContent = data.logs || 'No logs available';
            logDiv.scrollTop = logDiv.scrollHeight;
        }
        
        // Command execution
        async function runCommand() {
            const input = document.getElementById('command-input');
            const cmd = input.value.trim();
            
            if (!cmd) return;
            
            const output = document.getElementById('command-output');
            output.textContent += `\n$ ${cmd}\n`;
            
            try {
                // Ovo je pojednostavljeno - u stvarnosti treba API endpoint
                const res = await fetch('/api/command', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ command: cmd })
                });
                
                const data = await res.json();
                output.textContent += data.output || data.error || 'No output';
                
            } catch (error) {
                output.textContent += `Error: ${error.message}`;
            }
            
            input.value = '';
            output.scrollTop = output.scrollHeight;
        }
        
        // WebSocket connection
        function connectWebSocket() {
            const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
            ws = new WebSocket(`${protocol}//${window.location.host}`);
            
            ws.onmessage = (event) => {
                const data = JSON.parse(event.data);
                console.log('WebSocket message:', data);
            };
            
            ws.onopen = () => console.log('WebSocket connected');
            ws.onerror = (error) => console.error('WebSocket error:', error);
        }
        
        // Initialize
        document.addEventListener('DOMContentLoaded', () => {
            checkStatus();
            connectWebSocket();
            
            // Auto-refresh status every 30 seconds
            setInterval(checkStatus, 30000);
        });
    </script>
</body>
</html>
EOF

# ---------- 7. DEPLOYMENT SKRIPTA ----------
echo "7. ⚙️ Kreiram deployment skriptu..."

cat > direct-deploy.sh << 'EOF'
#!/bin/bash
# Direktni deployment skripta za CM4 → VPS

CONFIG_FILE="$HOME/.direct-deploy/config.sh"
LOG_FILE="$HOME/deploy-logs/deploy-$(date +%Y%m%d_%H%M%S).log"

# Default konfiguracija
if [ ! -f "$CONFIG_FILE" ]; then
    mkdir -p "$(dirname "$CONFIG_FILE")"
    cat > "$CONFIG_FILE" << 'CONFIGEOF'
#!/bin/bash
# Direct Deployment Configuration

# VPS Configuration
REMOTE_USER="deploy"
REMOTE_HOST="vps.your-server.com"
REMOTE_PORT="22"
REMOTE_PATH="/var/www/production"

# Local Project
LOCAL_PROJECT="$HOME/projects/myapp"

# SSH Key
SSH_KEY="$HOME/.ssh/id_rsa_vps"

# Application
APP_NAME="myapp"
APP_PORT="3000"
CONFIGEOF
    
    echo "📝 Konfiguracija kreirana: $CONFIG_FILE"
    echo "⚠️ Uredite fajl pre prvog korišćenja!"
fi

# Učitaj konfiguraciju
source "$CONFIG_FILE"

# Funkcije
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

deploy_full() {
    log "🚀 Starting FULL deployment..."
    
    # Provera SSH konekcije
    if ! ssh -p "$REMOTE_PORT" -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_HOST" "echo 'SSH OK'"; then
        log "❌ SSH connection failed"
        return 1
    fi
    
    # Rsync fajlovi
    log "📤 Syncing files to VPS..."
    rsync -avz -e "ssh -p $REMOTE_PORT -i $SSH_KEY" \
        --exclude node_modules \
        --exclude .git \
        --exclude *.log \
        "$LOCAL_PROJECT/" \
        "$REMOTE_USER@$REMOTE_HOST:$REMOTE_PATH/"
    
    # Instalacija zavisnosti
    log "📦 Installing dependencies..."
    ssh -p "$REMOTE_PORT" -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_HOST" "
        cd '$REMOTE_PATH'
        if [ -f 'package.json' ]; then
            npm ci --only=production
        fi
    "
    
    # Restart aplikacije
    log "🔄 Restarting application..."
    ssh -p "$REMOTE_PORT" -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_HOST" "
        cd '$REMOTE_PATH'
        if command -v pm2 >/dev/null; then
            pm2 restart '$APP_NAME' || pm2 start npm --name '$APP_NAME' -- start
        else
            pkill -f node 2>/dev/null
            npm start > app.log 2>&1 &
        fi
    "
    
    log "✅ Deployment completed!"
}

deploy_sync() {
    log "📤 Syncing files only..."
    rsync -avz -e "ssh -p $REMOTE_PORT -i $SSH_KEY" \
        --exclude node_modules \
        --exclude .git \
        "$LOCAL_PROJECT/" \
        "$REMOTE_USER@$REMOTE_HOST:$REMOTE_PATH/"
    log "✅ Files synced!"
}

deploy_restart() {
    log "🔄 Restarting application..."
    ssh -p "$REMOTE_PORT" -i "$SSH_KEY" "$REMOTE_USER@$REMOTE_HOST" "
        cd '$REMOTE_PATH'
        if command -v pm2 >/dev/null; then
            pm2 restart '$APP_NAME'
        else
            pkill -f node 2>/dev/null
            npm start > app.log 2>&1 &
        fi
    "
    log "✅ Application restarted!"
}

# Main
case "$1" in
    --deploy|--full)
        deploy_full
        ;;
    --sync)
        deploy_sync
        ;;
    --restart)
        deploy_restart
        ;;
    --help)
        echo "Usage: $0 [--deploy|--sync|--restart|--help]"
        echo "  --deploy   Full deployment (sync + install + restart)"
        echo "  --sync     Sync files only"
        echo "  --restart  Restart application on VPS"
        ;;
    *)
        echo "Usage: $0 [--deploy|--sync|--restart]"
        exit 1
        ;;
esac
EOF

chmod +x direct-deploy.sh

# ---------- 8. INSTALACIJA NPM PAKETA ----------
echo "8. 📦 Instaliram npm pakete..."
cd "$WEBUI_DIR"
npm install

# ---------- 9. KREIRANJE SYSTEMD SERVISA ----------
echo "9. 🚀 Kreiram systemd servis..."

cat > deploy-webui.service << EOF
[Unit]
Description=CM4 Deployment Web UI
After=network.target

[Service]
Type=simple
User=$USER
WorkingDirectory=$WEBUI_DIR
ExecStart=/usr/bin/npm start
Environment=NODE_ENV=production
Restart=always
RestartSec=10
StandardOutput=syslog
StandardError=syslog
SyslogIdentifier=deploy-webui

[Install]
WantedBy=multi-user.target
EOF

# ---------- 10. POSTAVKE FIREWALL-A ----------
echo "10. 🔐 Podešavam firewall..."

sudo ufw allow 22/tcp comment 'SSH'
sudo ufw allow 3001/tcp comment 'Deployment Web UI'
sudo ufw --force enable

# ---------- 11. STARTUP SKRIPTA ----------
echo "11. ⚡ Kreiram startup skripte..."

cat > start-deploy-ui.sh << 'EOF'
#!/bin/bash
cd "$HOME/deploy-webui"
npm start
EOF

chmod +x start-deploy-ui.sh

cat > stop-deploy-ui.sh << 'EOF'
#!/bin/bash
pkill -f "node.*webui-server"
echo "Web UI stopped"
EOF

chmod +x stop-deploy-ui.sh

# ---------- 12. KREIRANJE PROJEKTNOG DIREKTORIJUMA ----------
echo "12. 📁 Kreiram projektni direktorijum..."
mkdir -p "$HOME/projects/myapp"

# Primer package.json za test
cat > "$HOME/projects/myapp/package.json" << 'EOF'
{
  "name": "myapp",
  "version": "1.0.0",
  "description": "Test app for deployment",
  "main": "index.js",
  "scripts": {
    "start": "node index.js"
  },
  "dependencies": {
    "express": "^4.18.2"
  }
}
EOF

cat > "$HOME/projects/myapp/index.js" << 'EOF'
const express = require('express');
const app = express();
const PORT = process.env.PORT || 3000;

app.get('/', (req, res) => {
    res.send('Hello from CM4 deployed app!');
});

app.get('/health', (req, res) => {
    res.json({ status: 'healthy', time: new Date() });
});

app.listen(PORT, () => {
    console.log(`Server running on port ${PORT}`);
});
EOF

# ---------- 13. GENERISANJE SSH KLJUČA ----------
echo "13. 🔑 Generišem SSH ključ za VPS..."
if [ ! -f "$HOME/.ssh/id_rsa_vps" ]; then
    ssh-keygen -t rsa -b 4096 -f "$HOME/.ssh/id_rsa_vps" -N "" -q
    echo "✅ SSH key generated: $HOME/.ssh/id_rsa_vps"
    echo "📋 Public key:"
    cat "$HOME/.ssh/id_rsa_vps.pub"
    echo ""
    echo "⚠️ Kopirajte ovaj javni ključ na VPS u ~/.ssh/authorized_keys"
else
    echo "✓ SSH key već postoji"
fi

# ---------- 14. FINALNA INSTALACIJA ----------
echo "14. 🎯 Finalizujem instalaciju..."

# Kopiranje systemd servisa
sudo cp deploy-webui.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable deploy-webui
sudo systemctl start deploy-webui

# ---------- 15. PROVERA ----------
sleep 3
echo "15. 🔍 Proveravam instalaciju..."

# Provera da li servis radi
if sudo systemctl is-active --quiet deploy-webui; then
    echo "✅ Web UI servis je pokrenut"
else
    echo "⚠️ Servis nije pokrenut, pokrećem ručno..."
    cd "$WEBUI_DIR"
    nohup npm start > webui.log 2>&1 &
fi

# Provera porta
if ss -tlnp | grep :3001 > /dev/null; then
    echo "✅ Web UI sluša na portu 3001"
else
    echo "❌ Port 3001 nije otvoren"
fi

# ---------- 16. INFORMACIJE ZA KORISNIKA ----------
echo ""
echo "=========================================="
echo "🎉 INSTALACIJA ZAVRŠENA!"
echo "=========================================="
echo ""
echo "🌐 WEB UI DOSTUPAN NA:"
echo "   http://$CM4_IP:3001"
echo "   http://localhost:3001"
echo ""
echo "🔐 LOGIN PODACI:"
echo "   Username: admin"
echo "   Password: cm4deploy"
echo ""
echo "📁 DIREKTORIJUMI:"
echo "   Web UI: $WEBUI_DIR"
echo "   Projekti: $HOME/projects/"
echo "   Logovi: $HOME/deploy-logs/"
echo ""
echo "⚙️ UPRAVLJANJE SERVISOM:"
echo "   sudo systemctl start deploy-webui"
echo "   sudo systemctl stop deploy-webui"
echo "   sudo systemctl status deploy-webui"
echo "   journalctl -u deploy-webui -f"
echo ""
echo "🚀 BRZO POKRETANJE:"
echo "   cd $WEBUI_DIR && npm start"
echo ""
echo "📝 KONFIGURACIJA:"
echo "   1. Uredite VPS podešavanja:"
echo "      nano $HOME/.direct-deploy/config.sh"
echo "   2. Dodajte SSH ključ na VPS:"
echo "      ssh-copy-id -i ~/.ssh/id_rsa_vps deploy@vps.your-server.com"
echo ""
echo "=========================================="
echo "Next steps:"
echo "1. Otvorite browser i idite na http://$CM4_IP:3001"
echo "2. Uredite config.sh fajl sa VPS detaljima"
echo "3. Testirajte deployment kroz Web UI"
echo "=========================================="
