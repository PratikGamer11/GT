#!/bin/bash
# Color codes for cool output
GREEN='\e[1;32m'
RED='\e[1;31m'
NC='\e[0m'

TOKEN=$1
SERVER_IP="YOUR_CENTRAL_SERVER_IP" # Apne main web server ka IP yahan daalna

echo -e "${GREEN}[+] INITIALIZING NEXUS NODE INSTALLER FOR DEBIAN...${NC}"

if [ -z "$TOKEN" ]; then
    echo -e "${RED}[-]$ ERROR: Missing Unique Authentication Token. Installation aborted.${NC}"
    exit 1
fi

# 1. Update Packages & Install Node.js if missing
echo -e "${GREEN}[+] Syncing apt repositories & verifying Node.js core...${NC}"
sudo apt-get update -y &> /dev/null
if ! command -v node &> /dev/null; then
    curl -fsSL https://deb.nodesource.com/setup_18.x | sudo -E bash - &> /dev/null
    sudo apt-get install -y nodejs &> /dev/null
fi

# 2. Build Agent Environment Directory
sudo mkdir -p /etc/nexus-agent
cd /etc/nexus-agent

# 3. Create the Lightweight Node Agent
cat << EOF | sudo tee agent.js > /dev/null
const WebSocket = require('ws');
const pty = require('node-pty');
const si = require('systeminformation');
const os = require('os');

const TOKEN = "$TOKEN";
const ws = new WebSocket("ws://${SERVER_IP}:8080", {
    headers: { 'Authorization': TOKEN }
});

ws.on('open', () => {
    console.log('[Nexus] Channel linked via token authentication.');
    
    // Deploy interactive pty pseudoterminal native shell loop
    const ptyProcess = pty.spawn('bash', [], {
        name: 'xterm-color',
        cols: 80, rows: 24,
        cwd: process.env.HOME,
        env: process.env
    });

    ptyProcess.onData((data) => {
        ws.send(JSON.stringify({ event: 'terminal_output', data }));
    });

    ws.on('message', (message) => {
        const packet = JSON.parse(message);
        if (packet.event === 'terminal_input') ptyProcess.write(packet.data);
    });

    // 2-Second Telemetry Monitoring Pipeline Loop
    setInterval(async () => {
        try {
            const mem = await si.mem();
            const cpu = await si.currentLoad();
            const disk = await si.fsSize();
            const net = await si.networkStats();

            ws.send(JSON.stringify({
                event: 'stats',
                data: {
                    ramUsed: (mem.active / 1024 / 1024 / 1024).toFixed(2),
                    ramTotal: (mem.total / 1024 / 1024 / 1024).toFixed(2),
                    cpuLoad: cpu.currentLoad.toFixed(1),
                    diskFree: disk[0] ? (disk[0].available / 1024 / 1024 / 1024).toFixed(1) : '0',
                    netTx: net[0] ? (net[0].tx_bytes / 1024 / 1024).toFixed(2) : '0.00',
                    netRx: net[0] ? (net[0].rx_bytes / 1024 / 1024).toFixed(2) : '0.00'
                }
            }));
        } catch (e) {}
    }, 2000);
});

ws.on('close', () => process.exit(1));
EOF

# 4. Install production dependencies (including building native modules like node-pty on Linux)
sudo apt-get install -y build-essential python3 &> /dev/null
sudo npm install ws systeminformation node-pty --silent

# 5. Daemonize background operations via PM2
sudo npm install pm2 -g --silent
pm2 delete nexus-agent &> /dev/null
pm2 start agent.js --name "nexus-agent"
pm2 save &> /dev/null

echo -e "${GREEN}[+] SUCCESS! Debian Node Connected Securely.${NC}"
echo -e "${GREEN}[+] Active Token Registry: $TOKEN${NC}"
