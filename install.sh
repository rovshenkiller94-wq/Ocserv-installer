import asyncio, os, subprocess
from datetime import datetime, timedelta

from aiogram import Bot, Dispatcher
from aiogram.types import (
    Message, CallbackQuery,
    InlineKeyboardMarkup, InlineKeyboardButton
)
from aiogram.filters import Command

# ================== НАСТРОЙКИ ==================
BOT_TOKEN = "PUT_YOUR_BOT_TOKEN_HERE"
ADMIN_ID = 123456789
DATA_FILE = "/opt/vpn-bot/clients.txt"
# ===============================================

bot = Bot(BOT_TOKEN)
dp = Dispatcher()
state = {}

# ================== DATA ==================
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

def sh(cmd):
    return subprocess.getoutput(cmd)

# ================== КНОПКИ ==================
menu = InlineKeyboardMarkup(inline_keyboard=[
    [InlineKeyboardButton("➕ Создать VPN", callback_data="add"),
     InlineKeyboardButton("🔁 Продлить VPN", callback_data="extend")],

    [InlineKeyboardButton("❌ Удалить VPN", callback_data="delete"),
     InlineKeyboardButton("⏳ Проверить срок", callback_data="check")],

    [InlineKeyboardButton("📋 Список VPN", callback_data="list"),
     InlineKeyboardButton("🧹 Очистить просроченные", callback_data="cleanup")],

    [InlineKeyboardButton("🔄 Перезапуск ocserv", callback_data="ocserv_restart")],
])

def back_menu():
    return InlineKeyboardMarkup(inline_keyboard=[
        [InlineKeyboardButton("🔙 Назад", callback_data="menu")]
    ])

def confirm_delete():
    return InlineKeyboardMarkup(inline_keyboard=[
        [
            InlineKeyboardButton("✅ Да, удалить", callback_data="delete_confirm"),
            InlineKeyboardButton("🔙 Назад", callback_data="menu")
        ]
    ])

# ================== START ==================
@dp.message(Command("start"))
async def start(msg: Message):
    if msg.from_user.id != ADMIN_ID:
        return
    state.clear()
    await msg.answer("🛠 VPN Control Panel", reply_markup=menu)

# ================== CALLBACK ==================
@dp.callback_query()
async def callbacks(call: CallbackQuery):
    if call.from_user.id != ADMIN_ID:
        return

    d = call.data

    if d == "menu":
        state.clear()
        await call.message.answer("🛠 VPN Control Panel", reply_markup=menu)

    elif d == "delete":
        state["step"] = "delete_login"
        await call.message.answer("✏️ Введите логин VPN для удаления", reply_markup=back_menu())

    elif d == "delete_confirm":
        user = state.get("delete_user")
        if not user:
            await call.message.answer("❌ Ошибка", reply_markup=menu)
            return

        clients = [c for c in load_clients() if c[0] != user]
        save_clients(clients)
        sh(f"userdel -r {user} 2>/dev/null")

        state.clear()
        await call.message.answer(f"✅ VPN пользователь `{user}` удалён", reply_markup=menu)

    elif d == "cleanup":
        now = datetime.now()
        clients = load_clients()
        new = []

        for c in clients:
            if datetime.strptime(c[1], "%Y-%m-%d") >= now:
                new.append(c)
            else:
                sh(f"userdel -r {c[0]} 2>/dev/null")

        save_clients(new)
        await call.message.answer("🧹 Просроченные удалены", reply_markup=menu)

    elif d == "list":
        clients = load_clients()
        if not clients:
            await call.message.answer("📭 Список пуст", reply_markup=menu)
            return
        txt = "\n".join([f"{c[0]} — до {c[1]}" for c in clients])
        await call.message.answer(txt, reply_markup=menu)

    elif d == "ocserv_restart":
        sh("systemctl restart ocserv")
        await call.message.answer("🔄 ocserv перезапущен", reply_markup=menu)

# ================== TEXT ==================
@dp.message()
async def text(msg: Message):
    if msg.from_user.id != ADMIN_ID:
        return

    if state.get("step") == "delete_login":
        user = msg.text.strip()
        c = find_client(user)
        if not c:
            state.clear()
            await msg.answer("❌ Пользователь не найден", reply_markup=menu)
            return

        state["delete_user"] = user
        await msg.answer(
            f"⚠️ Вы уверены, что хотите удалить VPN для `{user}`?",
            reply_markup=confirm_delete()
        )

# ================== RUN ==================
async def main():
    await dp.start_polling(bot)

if __name__ == "__main__":
    asyncio.run(main())
