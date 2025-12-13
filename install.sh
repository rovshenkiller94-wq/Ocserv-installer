#!/bin/bash
set -e

if [ "$EUID" -ne 0 ]; then
  echo "Run as root"
  exit 1
fi

echo "=== VPN TELEGRAM PANEL INSTALL ==="

apt update -y
apt install -y python3 python3-pip ufw ocserv
pip3 install --upgrade pip
pip3 install aiogram

ufw allow 22
ufw --force enable

mkdir -p /opt/vpn-bot

cat > /opt/vpn-bot/bot.py <<'PY'
import asyncio, os, subprocess, time
from datetime import datetime, timedelta
from aiogram import Bot, Dispatcher
from aiogram.types import Message, CallbackQuery, InlineKeyboardMarkup, InlineKeyboardButton
from aiogram.filters import Command

BOT_TOKEN = "PUT_BOT_TOKEN"
ADMIN_ID = 111111111
DATA_FILE = "/opt/vpn-bot/clients.txt"

bot = Bot(BOT_TOKEN)
dp = Dispatcher()
state = {}

# ---------- DATA ----------
def load_clients():
    if not os.path.exists(DATA_FILE):
        return []
    with open(DATA_FILE) as f:
        return [x.strip().split("|") for x in f if x.strip()]

def save_clients(clients):
    with open(DATA_FILE, "w") as f:
        for c in clients:
            f.write("|".join(c) + "\n")

def find_client(name):
    for c in load_clients():
        if c[0] == name:
            return c
    return None

def cleanup_expired():
    now = datetime.now()
    new = []
    for u, d in load_clients():
        if datetime.strptime(d, "%Y-%m-%d") >= now:
            new.append([u, d])
        else:
            os.system(f"userdel {u} >/dev/null 2>&1")
    save_clients(new)

# ---------- SERVER STATUS ----------
def server_status():
    cpu = subprocess.getoutput("top -bn1 | grep 'Cpu(s)' | awk '{print 100-$8}'")
    mem = subprocess.getoutput(
        "free -m | awk 'NR==2{printf \"%s/%s MB (%.0f%%)\", $3,$2,$3*100/$2 }'"
    )
    iface = subprocess.getoutput("ip route | awk '/default/ {print $5}'")

    rx1 = int(open(f"/sys/class/net/{iface}/statistics/rx_bytes").read())
    tx1 = int(open(f"/sys/class/net/{iface}/statistics/tx_bytes").read())
    time.sleep(1)
    rx2 = int(open(f"/sys/class/net/{iface}/statistics/rx_bytes").read())
    tx2 = int(open(f"/sys/class/net/{iface}/statistics/tx_bytes").read())

    rx_speed = (rx2 - rx1) / 1024
    tx_speed = (tx2 - tx1) / 1024

    rx_total = rx2 / (1024**3)
    tx_total = tx2 / (1024**3)

    return (
        f"📊 Статус сервера\n\n"
        f"🧠 CPU: {cpu.strip()} %\n"
        f"💾 RAM: {mem}\n"
        f"🌐 Traffic:\n"
        f"   RX: {rx_total:.2f} GB\n"
        f"   TX: {tx_total:.2f} GB\n"
        f"🚀 Speed:\n"
        f"   ↓ {rx_speed:.1f} KB/s\n"
        f"   ↑ {tx_speed:.1f} KB/s"
    )

# ---------- MENUS ----------
def main_menu():
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton("➕ Создать VPN", callback_data="add"),
         InlineKeyboardButton("🔁 Продлить VPN", callback_data="extend")],
        [InlineKeyboardButton("❌ Удалить VPN", callback_data="delete"),
         InlineKeyboardButton("👀 Проверить срок", callback_data="check")],
        [InlineKeyboardButton("👥 Онлайн", callback_data="online"),
         InlineKeyboardButton("🔐 Сменить пароль", callback_data="password")],
        [InlineKeyboardButton("📋 Список VPN", callback_data="list"),
         InlineKeyboardButton("🧹 Очистить", callback_data="cleanup")],
        [InlineKeyboardButton("📊 Статус сервера", callback_data="status")],
        [InlineKeyboardButton("🔄 Перезагрузка ocserv", callback_data="restart")]
    ])

def back_menu():
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton("⬅️ Назад", callback_data="back")]
    ])

def extend_menu():
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton("➕ 7 дней", callback_data="ext_7"),
         InlineKeyboardButton("➕ 30 дней", callback_data="ext_30"),
         InlineKeyboardButton("➕ 90 дней", callback_data="ext_90")],
        [InlineKeyboardButton("⬅️ Назад", callback_data="back")]
    ])

def confirm_del(user):
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton("✅ Да", callback_data=f"confirm_del:{user}"),
         InlineKeyboardButton("⬅️ Назад", callback_data="back")]
    ])

# ---------- START ----------
@dp.message(Command("start"))
async def start(msg: Message):
    if msg.from_user.id != ADMIN_ID:
        return
    cleanup_expired()
    state.clear()
    await msg.answer("🛠 VPN Control Panel", reply_markup=main_menu())

# ---------- CALLBACKS ----------
@dp.callback_query()
async def cb(call: CallbackQuery):
    if call.from_user.id != ADMIN_ID:
        return
    d = call.data

    if d == "back":
        state.clear()
        await call.message.edit_text("🛠 VPN Control Panel", reply_markup=main_menu())

    elif d == "add":
        state["step"] = "add_user"
        await call.message.answer("Логин:", reply_markup=back_menu())

    elif d == "extend":
        state["step"] = "ext_user"
        await call.message.answer("Логин:", reply_markup=back_menu())

    elif d.startswith("ext_"):
        days = int(d.split("_")[1])
        user = state.get("user")
        clients = load_clients()
        for c in clients:
            if c[0] == user:
                new = datetime.strptime(c[1], "%Y-%m-%d") + timedelta(days=days)
                c[1] = new.strftime("%Y-%m-%d")
        save_clients(clients)
        state.clear()
        await call.message.answer("🔁 Продлено", reply_markup=main_menu())

    elif d == "delete":
        state["step"] = "del_user"
        await call.message.answer("Логин для удаления:", reply_markup=back_menu())

    elif d.startswith("confirm_del:"):
        user = d.split(":")[1]
        clients = [c for c in load_clients() if c[0] != user]
        save_clients(clients)
        os.system(f"userdel {user} >/dev/null 2>&1")
        state.clear()
        await call.message.answer(f"❌ {user} удалён", reply_markup=main_menu())

    elif d == "list":
        txt = "\n".join([f"{u} | {d}" for u,d in load_clients()]) or "Пусто"
        await call.message.answer(txt, reply_markup=main_menu())

    elif d == "cleanup":
        cleanup_expired()
        await call.message.answer("🧹 Готово", reply_markup=main_menu())

    elif d == "status":
        await call.message.answer(server_status(), reply_markup=main_menu())

    elif d == "restart":
        os.system("systemctl restart ocserv")
        await call.message.answer("🔄 ocserv перезапущен", reply_markup=main_menu())

# ---------- TEXT ----------
@dp.message()
async def text(msg: Message):
    if msg.from_user.id != ADMIN_ID:
        return

    if state.get("step") == "add_user":
        state["user"] = msg.text.strip()
        state["step"] = "add_days"
        await msg.answer("Срок (дни):", reply_markup=back_menu())

    elif state.get("step") == "add_days":
        days = int(msg.text.strip())
        until = (datetime.now() + timedelta(days=days)).strftime("%Y-%m-%d")
        clients = load_clients()
        clients.append([state["user"], until])
        save_clients(clients)
        os.system(f"useradd {state['user']} -s /usr/sbin/nologin")
        state.clear()
        await msg.answer("✅ VPN создан", reply_markup=main_menu())

    elif state.get("step") == "ext_user":
        state["user"] = msg.text.strip()
        await msg.answer("Выбери срок:", reply_markup=extend_menu())

    elif state.get("step") == "del_user":
        user = msg.text.strip()
        if not find_client(user):
            await msg.answer("❌ Не найден", reply_markup=main_menu())
            state.clear()
        else:
            await msg.answer(f"Удалить {user}?", reply_markup=confirm_del(user))
            state.clear()

async def main():
    cleanup_expired()
    await dp.start_polling(bot)

asyncio.run(main())
PY

cat > /etc/systemd/system/vpn-bot.service <<EOF
[Unit]
Description=VPN Telegram Panel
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

echo "=== DONE ==="
echo "Edit token: nano /opt/vpn-bot/bot.py"
