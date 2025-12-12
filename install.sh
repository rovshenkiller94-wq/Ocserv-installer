#!/bin/bash
set -e

# AUTO INSTALL: ocserv + Telegram bot (ALL-IN-ONE)

if [ "$EUID" -ne 0 ]; then
  echo "Run as root"
  exit 1
fi

apt update -y && apt upgrade -y
apt install -y ocserv ufw iptables-persistent curl python3 python3-pip
pip3 install aiogram paramiko

# Backup config
cp /etc/ocserv/ocserv.conf /etc/ocserv/ocserv.conf.bak 2>/dev/null || true

# ocserv config
cat > /etc/ocserv/ocserv.conf <<EOF
auth = "pam"
tcp-port = 443
udp-port = 443
run-as-user = nobody
run-as-group = daemon
server-cert = /etc/ssl/certs/ssl-cert-snakeoil.pem
server-key  = /etc/ssl/private/ssl-cert-snakeoil.key
max-clients = 200
max-same-clients = 1
ipv4-network = 10.10.10.0
ipv4-netmask = 255.255.255.0
dns = 1.1.1.1
dns = 8.8.8.8
route = default
compression = true
EOF

# Enable IP forward
echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-ocserv.conf
sysctl -p /etc/sysctl.d/99-ocserv.conf

# Firewall
ufw allow 443/tcp
ufw allow 443/udp
ufw --force enable

# NAT
IFACE=$(ip route | awk '/default/ {print $5}')
iptables -t nat -A POSTROUTING -s 10.10.10.0/24 -o $IFACE -j MASQUERADE
netfilter-persistent save

# Start ocserv
systemctl enable ocserv
systemctl restart ocserv

# Telegram bot
mkdir -p /opt/vpn-bot

cat > /opt/vpn-bot/bot.py <<'BOT'
from aiogram import Bot, Dispatcher, types
from aiogram.filters import Command
from aiogram.types import InlineKeyboardMarkup, InlineKeyboardButton
import asyncio, subprocess

BOT_TOKEN = "PUT_BOT_TOKEN_HERE"
ADMIN_ID = 111111111

bot = Bot(BOT_TOKEN)
dp = Dispatcher()
state = {}

def sh(cmd):
    return subprocess.getoutput(cmd)

menu = InlineKeyboardMarkup(inline_keyboard=[
    [InlineKeyboardButton("➕ Создать VPN", callback_data="add"),
     InlineKeyboardButton("🔁 Продлить VPN", callback_data="extend")],
    [InlineKeyboardButton("❌ Удалить VPN", callback_data="delete"),
     InlineKeyboardButton("👀 Проверить срок", callback_data="check")],
    [InlineKeyboardButton("👥 Онлайн", callback_data="online")],
    [InlineKeyboardButton("📋 Список VPN", callback_data="list")],
    [InlineKeyboardButton("🧹 Очистить просроченные", callback_data="cleanup")],
    [InlineKeyboardButton("🔄 Перезапуск ocserv", callback_data="restart")]
])

def confirm(action):
    return InlineKeyboardMarkup(inline_keyboard=[[
        InlineKeyboardButton("✅ Да", callback_data=f"yes_{action}"),
        InlineKeyboardButton("❌ Отмена", callback_data="cancel")
    ]])

@dp.message(Command("start"))
async def start(msg: types.Message):
    if msg.from_user.id != ADMIN_ID:
        return
    state.clear()
    await msg.answer("🛠 VPN Control Panel", reply_markup=menu)

@dp.callback_query()
async def cb(call: types.CallbackQuery):
    if call.from_user.id != ADMIN_ID:
        return
    d = call.data
    if d == "add":
        state["step"] = "login"
        await call.message.answer("Шаг 1️⃣ Введи логин")
    elif d == "delete":
        state["action"] = "delete"
        await call.message.answer("Введи логин для удаления")
    elif d == "cleanup":
        await call.message.answer("Очистить просроченные?", reply_markup=confirm("cleanup"))
    elif d == "restart":
        await call.message.answer("Перезапустить ocserv?", reply_markup=confirm("restart"))
    elif d == "online":
        await call.message.answer(sh("occtl show users") or "Никто не онлайн", reply_markup=menu)
    elif d == "list":
        await call.message.answer(sh("cut -d: -f1 /etc/passwd | grep vpn") or "Пусто", reply_markup=menu)
    elif d.startswith("yes_"):
        if d == "yes_cleanup":
            sh("for u in $(chage -l | grep expired | awk '{print $1}'); do userdel $u; done")
            await call.message.answer("🧹 Готово", reply_markup=menu)
        if d == "yes_restart":
            sh("systemctl restart ocserv")
            await call.message.answer("🔄 Перезапущен", reply_markup=menu)
        if d == "yes_delete":
            sh(f"userdel {state.get('user')}")
            await call.message.answer("❌ Удалён", reply_markup=menu)
        state.clear()
    elif d == "cancel":
        state.clear()
        await call.message.answer("Отменено", reply_markup=menu)

@dp.message()
async def text(msg: types.Message):
    if msg.from_user.id != ADMIN_ID:
        return
    if state.get("action") == "delete":
        state["user"] = msg.text.strip()
        await msg.answer(f"Удалить {state['user']}?", reply_markup=confirm("delete"))
        return
    if state.get("step") == "login":
        state["login"] = msg.text.strip()
        state["step"] = "days"
        await msg.answer("Шаг 2️⃣ Введи срок (дни)")
        return
    if state.get("step") == "days":
        state["days"] = msg.text.strip()
        state["step"] = "pass"
        await msg.answer("Шаг 3️⃣ Введи пароль")
        return
    if state.get("step") == "pass":
        sh(f"useradd {state['login']} -e $(date -d '+{state['days']} days' +'%Y-%m-%d') -s /usr/sbin/nologin")
        sh(f"echo '{state['login']}:{msg.text.strip()}' | chpasswd")
        state.clear()
        await msg.answer("✅ VPN создан", reply_markup=menu)

async def main():
    await dp.start_polling(bot)

asyncio.run(main())
BOT

# systemd service
cat > /etc/systemd/system/vpn-bot.service <<EOF
[Unit]
Description=VPN Telegram Bot
After=network.target

[Service]
ExecStart=/usr/bin/python3 /opt/vpn-bot/bot.py
Restart=always
User=root

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable vpn-bot
systemctl restart vpn-bot

echo "INSTALL COMPLETE"
