#!/usr/bin/env python3
"""
EyeRest · Windows 版
极简托盘护眼提醒 · 20-20-20 法则

与 macOS 版功能对齐：
  - 托盘图标（左键/右键菜单：设置 / 暂停 / 立即提醒 / 退出）
  - 时段内每 N 分钟提醒，休息 N 秒，提示音，音量
  - 每天 / 工作日 / 周末 / 自定义星期
  - 开机启动（注册表 Run）
  - 支持作者（二维码）
  - 关于（版本 / GitHub / 邮箱）

零联网、零上传。所有数据在本机。
"""

import os
import sys
import json
import time
import math
import wave
import struct
import threading
import datetime
from pathlib import Path

try:
    import tkinter as tk
    from tkinter import ttk, messagebox
except Exception as e:  # pragma: no cover
    print("tkinter 不可用:", e)
    sys.exit(1)

try:
    import pystray
except Exception:
    pystray = None

try:
    from PIL import Image, ImageDraw
except Exception:
    Image = None

APP_NAME = "EyeRest"
VERSION = "1.1.1"
REPO_URL = "https://github.com/muamylady-pixel/eyerest"
EMAIL = "kyan.31@outlook.com"

# ---- 路径 ----------------------------------------------------------------
APP_DIR = Path(os.getenv("APPDATA", Path.home())) / "EyeRest"
SETTINGS_PATH = APP_DIR / "settings.json"
SOUND_DIR = APP_DIR / "sounds"

# ---- 配置 ----------------------------------------------------------------
DEFAULTS = {
    "interval_minutes": 20,     # 提醒间隔
    "rest_seconds": 20,         # 每次休息
    "start_minute": 8 * 60 + 30,
    "end_minute": 20 * 60,
    "active_days": 127,         # bit0=周日 ... bit6=周六；127=每天 62=工作日 65=周末
    "sound": "glass",           # glass / soft / chime
    "volume": 0.5,              # 0.0 - 1.0
    "autostart": False,
}
SOUND_KINDS = {"glass": " Glass 玻璃", "soft": " Soft 柔声", "chime": " Chime 叮咚"}


def load_settings():
    s = dict(DEFAULTS)
    try:
        if SETTINGS_PATH.exists():
            s.update(json.loads(SETTINGS_PATH.read_text(encoding="utf-8")))
    except Exception:
        pass
    return s


def save_settings(s):
    APP_DIR.mkdir(parents=True, exist_ok=True)
    SETTINGS_PATH.write_text(json.dumps(s, ensure_ascii=False, indent=2), encoding="utf-8")


def hhmm(minute):
    return "%02d:%02d" % (minute // 60, minute % 60)


def active_day(s, dt):
    """bit0=周日 ... bit6=周六"""
    weekday = (dt.weekday() + 1) % 7  # python: Mon=0 -> 周日=0
    return bool(s["active_days"] & (1 << weekday))


def in_window(s, dt):
    m = dt.hour * 60 + dt.minute
    start, end = s["start_minute"], s["end_minute"]
    if start == end:
        return True
    if start < end:
        return start <= m < end
    return m >= start or m < end  # 跨午夜


# ---- 提示音生成（无外部素材，自合成，无版权问题） -------------------------
def synth_tone(kind, volume):
    """返回 (采样率, 样本列表)"""
    rate = 22050
    notes = {
        "glass": [(880, 0.55), (1320, 0.35)],
        "soft":  [(523, 0.6), (392, 0.5)],
        "chime": [(784, 0.35), (1046, 0.35), (1318, 0.45)],
    }[kind]
    samples = []
    for freq, dur in notes:
        n = int(rate * dur)
        for i in range(n):
            t = i / rate
            env = min(1.0, i / (rate * 0.01)) * (1.0 - i / n) ** 1.4
            val = math.sin(2 * math.pi * freq * t) * env
            val += math.sin(2 * math.pi * freq * 2 * t) * env * 0.18
            samples.append(int(32767 * val * 0.55 * volume))
    return rate, samples


def sound_file(kind, volume):
    SOUND_DIR.mkdir(parents=True, exist_ok=True)
    vol_key = round(volume * 10) / 10
    path = SOUND_DIR / ("%s_%d.wav" % (kind, int(vol_key * 100)))
    if path.exists():
        return str(path)
    rate, samples = synth_tone(kind, vol_key)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", max(-32767, min(32767, s))) for s in samples))
    return str(path)


def play_sound(kind, volume):
    try:
        import winsound
        f = sound_file(kind, volume)
        winsound.PlaySound(f, winsound.SND_FILENAME | winsound.SND_ASYNC)
    except Exception:
        pass


# ---- 开机启动（注册表 Run） ------------------------------------------------
def set_autostart(on):
    import winreg
    key = r"Software\Microsoft\Windows\CurrentVersion\Run"
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key, 0, winreg.KEY_SET_VALUE) as k:
            if on:
                exe = sys.executable
                if getattr(sys, "frozen", False):
                    exe = sys.executable
                winreg.SetValueEx(k, APP_NAME, 0, winreg.REG_SZ, '"%s" --autostart' % exe)
            else:
                try:
                    winreg.DeleteValue(k, APP_NAME)
                except FileNotFoundError:
                    pass
    except Exception:
        pass


def autostart_enabled():
    import winreg
    key = r"Software\Microsoft\Windows\CurrentVersion\Run"
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key) as k:
            winreg.QueryValueEx(k, APP_NAME)
            return True
    except Exception:
        return False


# ---- 主题 ----------------------------------------------------------------
BG = "#0E5149"
BG2 = "#0A3B36"
FG = "#F2FBF8"
MUTED = "#8FB8B0"
ACCENT = "#3DE0C9"
CARD = "#0B443D"


def apply_theme(root):
    style = ttk.Style(root)
    try:
        style.theme_use("clam")
    except Exception:
        pass
    root.configure(bg=BG)
    style.configure(".", background=BG, foreground=FG, fieldbackground=BG2,
                    selectbackground=ACCENT, selectforeground=BG2,
                    font=("Segoe UI", 10))
    style.configure("TFrame", background=BG)
    style.configure("Card.TFrame", background=CARD)
    style.configure("TLabel", background=BG, foreground=FG)
    style.configure("Muted.TLabel", background=BG, foreground=MUTED, font=("Segoe UI", 9))
    style.configure("Title.TLabel", background=BG, foreground=FG, font=("Segoe UI", 20, "bold"))
    style.configure("Sub.TLabel", background=BG, foreground=MUTED, font=("Segoe UI", 10))
    style.configure("TButton", background=ACCENT, foreground=BG2, borderwidth=0,
                    padding=(14, 8), font=("Segoe UI", 10, "bold"))
    style.map("TButton", background=[("active", "#5EEBD6")])
    style.configure("Flat.TButton", background=CARD, foreground=FG, font=("Segoe UI", 10))
    style.map("Flat.TButton", background=[("active", BG2)])
    style.configure("TNotebook", background=BG, borderwidth=0)
    style.configure("TNotebook.Tab", background=BG2, foreground=MUTED, padding=(16, 8))
    style.map("TNotebook.Tab", background=[("selected", BG)], foreground=[("selected", FG)])
    style.configure("TSpinbox", fieldbackground=BG2, foreground=FG, arrowcolor=FG)
    style.configure("TCombobox", fieldbackground=BG2, foreground=FG)
    style.configure("Horizontal.TScale", background=BG, troughcolor=BG2)
    style.configure("TCheckbutton", background=BG, foreground=FG)


# ---- 主应用 --------------------------------------------------------------
class EyeRestApp:
    def __init__(self):
        self.settings = load_settings()
        self.paused = False
        self.stop_flag = False
        self.last_reminder = None
        self.reminder_win = None
        self.settings_win = None
        self.countdown_end = None

        self.root = tk.Tk()
        self.root.withdraw()
        self.root.title(APP_NAME)
        apply_theme(self.root)

        # 托盘
        self.tray = None
        if pystray and Image:
            self._start_tray()

        # 规则循环
        threading.Thread(target=self._loop, daemon=True).start()

    # ---- 托盘 ----------------------------------------------------------
    def _tray_image(self):
        img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle([2, 2, 62, 62], radius=14, fill=(14, 81, 73, 255))
        d.ellipse([14, 22, 50, 42], fill=(242, 251, 248, 255))
        d.ellipse([26, 26, 38, 38], fill=(14, 81, 73, 255))
        d.ellipse([29, 29, 35, 35], fill=(242, 251, 248, 255))
        return img

    def _start_tray(self):
        def open_settings(icon=None, item=None):
            self.root.after(0, self.show_settings)

        def toggle(icon=None, item=None):
            self.paused = not self.paused
            self._rebuild_tray_menu()

        def demo(icon=None, item=None):
            self.root.after(0, self.show_reminder)

        def quit_app(icon=None, item=None):
            self.stop_flag = True
            if self.tray:
                self.tray.stop()
            self.root.after(0, self.root.destroy)

        menu = pystray.Menu(
            pystray.MenuItem("打开设置…", open_settings, default=True),
            pystray.MenuItem(lambda i: "继续提醒" if self.paused else "暂停提醒", toggle),
            pystray.MenuItem("立即提醒一次", demo),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("退出 EyeRest", quit_app),
        )
        self.tray = pystray.Icon(APP_NAME, self._tray_image(), "EyeRest 护眼提醒 · 每 %d 分钟休息 %d 秒" % (
            self.settings["interval_minutes"], self.settings["rest_seconds"]), menu)
        threading.Thread(target=self.tray.run, daemon=True).start()

    def _rebuild_tray_menu(self):
        if not self.tray:
            return
        try:
            self.tray.title = "EyeRest 护眼提醒" + ("（已暂停）" if self.paused else "")
        except Exception:
            pass

    # ---- 规则循环 ------------------------------------------------------
    def _loop(self):
        while not self.stop_flag:
            time.sleep(2)
            if self.paused:
                continue
            now = datetime.datetime.now()
            s = self.settings
            if not active_day(s, now) or not in_window(s, now):
                continue
            if self.last_reminder is None:
                self.last_reminder = now
                continue
            if (now - self.last_reminder).total_seconds() >= s["interval_minutes"] * 60:
                self.last_reminder = now
                self.root.after(0, self.show_reminder)

    # ---- 提醒窗 --------------------------------------------------------
    def show_reminder(self):
        if self.reminder_win and tk.Toplevel.winfo_exists(self.reminder_win):
            self.reminder_win.lift()
            return
        w = tk.Toplevel(self.root)
        self.reminder_win = w
        w.title("护眼提醒")
        w.configure(bg=BG)
        w.attributes("-topmost", True)
        w.resizable(False, False)
        w.geometry("420x260")
        w.update_idletasks()
        x = (w.winfo_screenwidth() - 420) // 2
        y = (w.winfo_screenheight() - 260) // 2
        w.geometry("+%d+%d" % (x, y))

        inner = tk.Frame(w, bg=BG, padx=34, pady=30)
        inner.pack(fill="both", expand=True)
        tk.Label(inner, text="休息一下", bg=BG, fg=FG,
                 font=("Segoe UI", 26, "bold")).pack(anchor="w")
        tk.Label(inner, text="该让眼睛歇 %d 秒了" % self.settings["rest_seconds"],
                 bg=BG, fg=MUTED, font=("Segoe UI", 13)).pack(anchor="w", pady=(6, 0))
        countdown = tk.Label(inner, text="", bg=BG, fg=ACCENT, font=("Segoe UI", 20, "bold"))
        countdown.pack(pady=(14, 0))

        btn = tk.Button(inner, text="休息一下，计时 %d 秒" % self.settings["rest_seconds"],
                        bg=ACCENT, fg=BG2, relief="flat", font=("Segoe UI", 11, "bold"),
                        padx=18, pady=9, activebackground="#5EEBD6", activeforeground=BG2)
        btn.pack(pady=(16, 0))
        self._rest_btn = btn
        self._rest_countdown = countdown
        self._rest_state = "idle"
        btn.configure(command=lambda: self._start_rest(w, btn, countdown))
        w.protocol("WM_DELETE_WINDOW", lambda: self._close_reminder(w))

    def _start_rest(self, w, btn, countdown):
        if self._rest_state != "idle":
            return
        self._rest_state = "running"
        total = int(self.settings["rest_seconds"])
        end = time.time() + total

        def tick():
            if self.stop_flag or not (self.reminder_win and tk.Toplevel.winfo_exists(w)):
                return
            left = int(math.ceil(end - time.time()))
            if left > 0:
                countdown.configure(text="%d 秒" % left)
                btn.configure(state="disabled", text="休息中…")
                w.after(200, tick)
            else:
                countdown.configure(text="休息完成")
                btn.configure(state="normal", text="关闭",
                               command=lambda: self._close_reminder(w))
                play_sound(self.settings["sound"], self.settings["volume"])
                self._rest_state = "done"

        w.after(200, tick)

    def _close_reminder(self, w):
        self._rest_state = "idle"
        self.reminder_win = None
        try:
            w.destroy()
        except Exception:
            pass

    # ---- 设置窗 --------------------------------------------------------
    def show_settings(self):
        if self.settings_win and tk.Toplevel.winfo_exists(self.settings_win):
            self.settings_win.lift()
            return
        w = tk.Toplevel(self.root)
        self.settings_win = w
        w.title("EyeRest 护眼提醒")
        w.configure(bg=BG)
        w.geometry("560x420")
        w.minsize(560, 420)
        w.update_idletasks()
        x = (w.winfo_screenwidth() - 560) // 2
        y = (w.winfo_screenheight() - 420) // 2
        w.geometry("+%d+%d" % (x, y))

        nb = ttk.Notebook(w)
        nb.pack(fill="both", expand=True, padx=0, pady=0)

        tab1 = ttk.Frame(nb)
        tab2 = ttk.Frame(nb)
        tab3 = ttk.Frame(nb)
        nb.add(tab1, text="  提醒设置  ")
        nb.add(tab2, text="  支持作者  ")
        nb.add(tab3, text="  关于  ")

        self._build_settings(tab1)
        self._build_support(tab2)
        self._build_about(tab3)

    def _build_settings(self, parent):
        f = tk.Frame(parent, bg=BG, padx=34, pady=26)
        f.pack(fill="both", expand=True)

        tk.Label(f, text="提醒设置", bg=BG, fg=FG, font=("Segoe UI", 18, "bold")).pack(anchor="w")
        tk.Label(f, text="时间、周期、提示音即时生效", bg=BG, fg=MUTED,
                 font=("Segoe UI", 9)).pack(anchor="w", pady=(2, 18))

        grid = tk.Frame(f, bg=BG)
        grid.pack(fill="x")

        self.var_interval = tk.IntVar(value=self.settings["interval_minutes"])
        tk.Label(grid, text="提醒间隔（分钟）", bg=BG, fg=MUTED, font=("Segoe UI", 9)).grid(row=0, column=0, sticky="w")
        tk.Spinbox(grid, from_=1, to=180, textvariable=self.var_interval, width=8,
                   bg=BG2, fg=FG, buttonbackground=CARD, relief="flat",
                   font=("Segoe UI", 10)).grid(row=1, column=0, sticky="w", pady=(2, 10))

        self.var_rest = tk.IntVar(value=self.settings["rest_seconds"])
        tk.Label(grid, text="每次休息（秒）", bg=BG, fg=MUTED, font=("Segoe UI", 9)).grid(row=0, column=1, sticky="w", padx=(24, 0))
        tk.Spinbox(grid, from_=5, to=120, textvariable=self.var_rest, width=8,
                   bg=BG2, fg=FG, buttonbackground=CARD, relief="flat",
                   font=("Segoe UI", 10)).grid(row=1, column=1, sticky="w", padx=(24, 0), pady=(2, 10))

        tk.Label(grid, text="开始时间", bg=BG, fg=MUTED, font=("Segoe UI", 9)).grid(row=2, column=0, sticky="w")
        self.var_start = tk.StringVar(value=hhmm(self.settings["start_minute"]))
        tk.Entry(grid, textvariable=self.var_start, width=8, bg=BG2, fg=FG, relief="flat",
                 insertbackground=FG).grid(row=3, column=0, sticky="w", pady=(2, 10))

        tk.Label(grid, text="结束时间", bg=BG, fg=MUTED, font=("Segoe UI", 9)).grid(row=2, column=1, sticky="w", padx=(24, 0))
        self.var_end = tk.StringVar(value=hhmm(self.settings["end_minute"]))
        tk.Entry(grid, textvariable=self.var_end, width=8, bg=BG2, fg=FG, relief="flat",
                 insertbackground=FG).grid(row=3, column=1, sticky="w", padx=(24, 0), pady=(2, 10))

        # 周期
        tk.Label(f, text="提醒周期", bg=BG, fg=MUTED, font=("Segoe UI", 9)).pack(anchor="w", pady=(8, 2))
        self.var_preset = tk.StringVar(value=self._preset_name())
        ttk.Combobox(f, textvariable=self.var_preset, values=["每天", "工作日", "周末", "自定义"],
                     state="readonly", width=18).pack(anchor="w")
        self.var_preset.trace_add("write", lambda *a: self._on_preset())

        self.day_vars = []
        days = ["日", "一", "二", "三", "四", "五", "六"]
        dayrow = tk.Frame(f, bg=BG)
        dayrow.pack(anchor="w", pady=(6, 0))
        for i, d in enumerate(days):
            v = tk.BooleanVar(value=bool(self.settings["active_days"] & (1 << i)))
            self.day_vars.append(v)
            cb = tk.Checkbutton(dayrow, text=d, variable=v, bg=BG, fg=FG,
                                activebackground=BG, activeforeground=ACCENT,
                                selectcolor=BG2, font=("Segoe UI", 10))
            cb.pack(side="left", padx=2)

        # 提示音
        row_f = tk.Frame(f, bg=BG)
        row_f.pack(fill="x", pady=(16, 0))
        tk.Label(row_f, text="提示音", bg=BG, fg=MUTED, font=("Segoe UI", 9)).pack(anchor="w")
        self.var_sound = tk.StringVar(value=self.settings["sound"])
        ttk.Combobox(row_f, textvariable=self.var_sound, values=list(SOUND_KINDS.values()),
                     state="readonly", width=18).pack(side="left")
        tk.Button(row_f, text="试听", bg=CARD, fg=FG, relief="flat", padx=10, pady=2,
                  command=self._preview_sound).pack(side="left", padx=(8, 0))

        # 音量
        vol_f = tk.Frame(f, bg=BG)
        vol_f.pack(fill="x", pady=(12, 0))
        tk.Label(vol_f, text="音量 %d%%" % int(self.settings["volume"] * 100),
                 bg=BG, fg=MUTED, font=("Segoe UI", 9)).pack(anchor="w")
        self.var_volume = tk.IntVar(value=int(self.settings["volume"] * 100))
        self.vol_label = tk.Label(vol_f, text="", bg=BG, fg=MUTED, font=("Segoe UI", 9))
        scale = tk.Scale(vol_f, from_=0, to=100, orient="horizontal", variable=self.var_volume,
                         bg=BG, fg=FG, highlightthickness=0, troughcolor=BG2,
                         length=300, showvalue=False,
                         command=lambda v: self.vol_label.configure(text="音量 %s%%" % v))
        scale.pack(side="left")

        # 开机启动
        self.var_autostart = tk.BooleanVar(value=autostart_enabled())
        tk.Checkbutton(f, text="开机自动启动", variable=self.var_autostart, bg=BG, fg=FG,
                       activebackground=BG, activeforeground=ACCENT, selectcolor=BG2,
                       font=("Segoe UI", 10)).pack(anchor="w", pady=(10, 0))

        # 按钮
        btnrow = tk.Frame(f, bg=BG)
        btnrow.pack(fill="x", side="bottom", pady=(16, 0))
        tk.Button(btnrow, text="保存并应用", bg=ACCENT, fg=BG2, relief="flat",
                  font=("Segoe UI", 10, "bold"), padx=18, pady=8,
                  command=self._save).pack(side="right")
        tk.Button(btnrow, text="立即试听一次提醒", bg=CARD, fg=FG, relief="flat",
                  font=("Segoe UI", 10), padx=12, pady=8,
                  command=self.show_reminder).pack(side="left")

    def _preset_name(self):
        d = self.settings["active_days"]
        if d == 127:
            return "每天"
        if d == 62:
            return "工作日"
        if d == 65:
            return "周末"
        return "自定义"

    def _on_preset(self):
        name = self.var_preset.get()
        mapping = {"每天": 127, "工作日": 62, "周末": 65}
        if name in mapping:
            bits = mapping[name]
            for i, v in enumerate(self.day_vars):
                v.set(bool(bits & (1 << i)))

    def _preview_sound(self):
        kind = self._sound_key()
        play_sound(kind, self.var_volume.get() / 100.0)

    def _sound_key(self):
        cur = self.var_sound.get()
        for k, label in SOUND_KINDS.items():
            if label == cur:
                return k
        return "glass"

    def _build_support(self, parent):
        f = tk.Frame(parent, bg=BG, padx=30, pady=22)
        f.pack(fill="both", expand=True)
        tk.Label(f, text="支持作者", bg=BG, fg=FG, font=("Segoe UI", 18, "bold")).pack(anchor="w")
        tk.Label(f, text="欢迎请我喝杯咖啡，金额随意。", bg=BG, fg=MUTED,
                 font=("Segoe UI", 9)).pack(anchor="w", pady=(2, 16))

        row = tk.Frame(f, bg=BG)
        row.pack()
        self._qr_images = []
        for name, caption in (("qr-alipay.png", "支付宝"), ("qr-wechat.png", "微信")):
            cell = tk.Frame(row, bg=BG)
            cell.pack(side="left", padx=10)
            img = self._load_qr(name, 150)
            if img:
                lab = tk.Label(cell, image=img, bg=BG, bd=0)
                lab.image = img
                self._qr_images.append(img)
                lab.pack()
                tk.Label(cell, text=caption, bg=BG, fg=MUTED, font=("Segoe UI", 10)).pack(pady=(4, 0))

    def _load_qr(self, name, size):
        try:
            base = Path(getattr(sys, "_MEIPASS", Path(__file__).parent.parent))
            p = Path(base) / "assets" / name
            if not p.exists():
                p = Path(__file__).parent.parent / "assets" / name
            img = Image.open(p).convert("RGB")
            img.thumbnail((size, size), Image.LANCZOS)
            from PIL import ImageTk
            return ImageTk.PhotoImage(img)
        except Exception:
            return None

    def _build_about(self, parent):
        f = tk.Frame(parent, bg=BG, padx=30, pady=22)
        f.pack(fill="both", expand=True)
        tk.Label(f, text=APP_NAME, bg=BG, fg=FG, font=("Segoe UI", 22, "bold")).pack(anchor="w")
        tk.Label(f, text="版本 %s · 免费开源" % VERSION, bg=BG, fg=MUTED,
                 font=("Segoe UI", 10)).pack(anchor="w", pady=(2, 14))
        tk.Label(f, text="极简的 Windows 托盘护眼提醒。\n每 %d 分钟提醒你休息 %d 秒，不打扰、不联网。" % (
            self.settings["interval_minutes"], self.settings["rest_seconds"]),
                 bg=BG, fg=FG, justify="left", font=("Segoe UI", 11)).pack(anchor="w")
        tk.Label(f, text=REPO_URL, bg=BG, fg=ACCENT, font=("Segoe UI", 10), cursor="hand2").pack(
            anchor="w", pady=(14, 2))
        tk.Label(f, text="BUG 反馈 / 使用疑问：" + EMAIL, bg=BG, fg=MUTED,
                 font=("Segoe UI", 9)).pack(anchor="w", pady=(10, 0))
        tk.Label(f, text="MIT License · 数据全在本机", bg=BG, fg=MUTED,
                 font=("Segoe UI", 9)).pack(anchor="w", side="bottom")

    def _save(self):
        try:
            interval = int(self.var_interval.get())
            rest = int(self.var_rest.get())
            sh, sm = map(int, self.var_start.get().split(":"))
            eh, em = map(int, self.var_end.get().split(":"))
        except Exception:
            messagebox.showerror("输入有误", "时间格式请用 HH:MM，比如 08:30")
            return
        days = 0
        for i, v in enumerate(self.day_vars):
            if v.get():
                days |= (1 << i)
        self.settings.update({
            "interval_minutes": max(1, min(180, interval)),
            "rest_seconds": max(5, min(120, rest)),
            "start_minute": sh * 60 + sm,
            "end_minute": eh * 60 + em,
            "active_days": days,
            "sound": self._sound_key(),
            "volume": self.var_volume.get() / 100.0,
        })
        save_settings(self.settings)
        on = self.var_autostart.get()
        set_autostart(on)
        self.settings["autostart"] = on
        save_settings(self.settings)
        self.last_reminder = None
        if self.tray:
            try:
                self.tray.title = "EyeRest 护眼提醒 · 每 %d 分钟休息 %d 秒" % (
                    self.settings["interval_minutes"], self.settings["rest_seconds"])
            except Exception:
                pass
        messagebox.showinfo("已保存", "设置已更新，立即生效。")

    def run(self):
        self.root.mainloop()


def main():
    # Windows 开机启动会带 --autostart 参数，正常启动即可（静默进入托盘）
    app = EyeRestApp()
    if pystray is None:
        print("警告：pystray / Pillow 未安装，托盘不可用")
    app.run()


if __name__ == "__main__":
    main()
