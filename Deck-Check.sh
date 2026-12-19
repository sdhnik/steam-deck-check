#!/usr/bin/env bash
# Deck Check · SteamOS Desktop Mode · v1.0
# No sudo, no downloads. Only creates a new local text report.
umask 077
export PATH=/usr/bin:/bin
if [[ ! -t 1 && "$1" != "--window" && "$1" != "--preview-only" ]] && command -v konsole >/dev/null; then
    exec konsole -e /bin/bash "$0" --window
fi
printf '\n  DECK CHECK    /    1.0\n\n  Перевіряю внутрішній диск. Зачекай, будь ласка…\n'
if ! command -v python3 >/dev/null; then
    echo 'Для перевірки потрібен Python 3. Дані не змінено.'
    read -r -p 'Enter — закрити вікно.'
    exit 1
fi
python3 -IB - "$@" <<'PYTHON'
import os, re, sys, shutil, tempfile, subprocess
from collections import defaultdict
from datetime import datetime
from pathlib import Path

home = Path.home().resolve()
test = "--preview-only" in sys.argv
roots = [home / ".local/share/Steam", home / ".steam/steam", home / ".steam/root"]
steam = next((p.resolve() for p in roots if (p / "steamapps").is_dir()), None)
apps = steam / "steamapps" if steam else None
now = datetime.now()
report = []
notes = []
def size(n):
    if n < 0:
        return "—"
    if n >= 2**30:
        return "%.2f GiB" % (n / 2**30)
    return "%.1f MiB" % (n / 2**20)

def row(label, n):
    report.append("%11s   %s" % (size(n), label))

def measure(base, depth):
    # GNU du counts allocated blocks. Do not follow symlinks or cross filesystems.
    data = {}
    cmd = ["du", "-x", "-B1", "-0", "--max-depth="+str(depth), "--", str(base)]
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if result.returncode:
        notes.append("Частина папок недоступна або змінилася під час перевірки.")
    for entry in result.stdout.split(b"\0"):
        number, sep, path = entry.partition(b"\t")
        if sep and number.isdigit():
            data[Path(os.fsdecode(path))] = int(number)
    return data

def children(directory):
    return sorted(((v,p.name) for p,v in sizes.items() if p.parent == directory), reverse=True)

disk = shutil.disk_usage(home)
report.append("DECK CHECK  1.0     " + now.strftime("%Y-%m-%d %H:%M"))
report.append("\nДИСК  /  розділ домашньої папки")
row("Доступно", disk.free)
row("Використано", disk.used)
row("Місткість розділу", disk.total)
sizes = measure(home, 1)
if steam:
    if home in steam.parents and steam.stat().st_dev == home.stat().st_dev:
        sizes.update(measure(steam, 3))
    else:
        notes.append("Бібліотека Steam поза домашнім розділом. Її пропущено.")
        steam = apps = None
else:
    notes.append("Не знайдено стандартної бібліотеки Steam.")
for suffix in (".local/share/Trash",".local/share/flatpak"):
    p = home / suffix
    if p.is_dir() and home in p.resolve().parents and p.resolve() == p:
        sizes.update(measure(p, 0))

if apps:
    workshop = apps / "workshop/content"
    if workshop.is_dir() and workshop.resolve() == workshop:
        sizes.update(measure(workshop, 1))
    names, installs = {}, {}
    for manifest in apps.glob("appmanifest_*.acf"):
        m = re.fullmatch(r"appmanifest_(\d+)\.acf",manifest.name)
        if not m or manifest.is_symlink() or not manifest.is_file():
            continue
        try:
            with manifest.open(encoding="utf-8", errors="replace") as f:
                fields = dict(re.findall(r'(?m)^\s*"(name|installdir)"\s*"([^"\n]*)"',f.read(262144)))
        except OSError:
            notes.append("Деякі маніфести ігор недоступні.")
            continue
        appid = m.group(1)
        title = "".join(c for c in fields.get("name","") if c.isprintable())[:85].strip()
        names[appid] = title or "Steam App " + appid
        if fields.get("installdir"):
            installs[fields["installdir"]] = appid
    groups = defaultdict(list)
    for n, folder in children(apps / "common"):
        appid = installs.get(folder)
        title = names.get(appid, "")
        if re.match(r"^Proton(?:\s|$|[-_])", title or folder, re.I):
            group = "Версії Proton"
        elif re.match(r"^(Steam Linux Runtime|SteamLinuxRuntime|Steamworks |SteamworksShared|SteamVR)", title or folder,re.I):
            group = "Системні компоненти Steam"
        elif not appid:
            group = "Папки common без відомого маніфесту"
        else:
            group = "Ігри та інші застосунки"
        groups[group].append((n,title+" ["+appid+"]" if appid else "Без маніфесту"))
    report.append("\nSTEAM  /  використання місця")
    row("Усього Steam",sizes.get(steam,-1))
    row("  steamapps",sizes.get(apps,-1))
    row("  └ common",sizes.get(apps/"common",0))
    for group, items in groups.items():
        row("       "+group,sum(n for n,t in items))
    for key,label in [("shadercache","Кеш шейдерів"),("compatdata","Середовища ігор Proton"),
                      ("downloading","Поточні завантаження"),("temp","Тимчасові файли"),
                      ("workshop","Майстерня Steam")]:
        row("  "+label+" ("+key+")",sizes.get(apps/key,0))
    for key,label in [("userdata","Дані користувачів Steam"),("depotcache","Кеш завантажень Steam"),
                      ("compatibilitytools.d","Додаткові версії Proton та інші інструменти"),
                      ("appcache","Кеш клієнта Steam"),("logs","Журнали Steam")]:
        row(label,sizes.get(steam/key,0))
    for group,items in groups.items():
        report.append("\n"+group.upper())
        for n,label in items[:50]:
            row(label,n)
        if len(items)>50:
            report.append("Показано 50 найбільших папок із "+str(len(items)))
    for folder in ("shadercache","compatdata","downloading","workshop/content"):
        entries = children(apps / folder)
        if not entries:
            continue
        report.append("\n"+folder.upper()+"  /  найбільші папки")
        unknown = 0
        for i,(n,appid) in enumerate(entries):
            if appid not in names:
                unknown += n
            if i<25:
                label = names.get(appid,"Маніфест не знайдено")
                row(label+(" ["+appid+"]" if re.fullmatch(r"[0-9]{1,10}",appid) else ""),n)
        if unknown:
            row("Разом без відповідного маніфесту",unknown)
    report.append("\nВідсутність маніфесту не означає, що папку можна видалити.")
    report.append("У compatdata можуть бути локальні збереження.")
report.append("\nДОМАШНЯ ПАПКА  /  вибрані категорії")
row("Усього в домашній папці, включно зі Steam",sizes.get(home,-1))
for key,label in [(".cache","Кеш застосунків"),(".var","Дані застосунків Flatpak"),
                  (".local/share/flatpak","Локально встановлені Flatpak"),
                  (".local/share/Trash","Кошик"),("Downloads","Завантаження"),
                  ("Videos","Відео"),("Pictures","Зображення"),("Desktop","Робочий стіл")]:
    row(label,sizes.get(home/key,0))
report.append("\nПідсумки містять вкладені категорії. Їх не слід додавати.")
report.extend(dict.fromkeys(notes))
body = "\n".join(report)+"\n"
print(body,flush=True)
if test:
    sys.exit(0)
dest = home/"Desktop"
if shutil.which("xdg-user-dir"):
    x = subprocess.run(["xdg-user-dir","DESKTOP"],stdout=subprocess.PIPE,text=True)
    if x.returncode == 0 and x.stdout.strip():
        dest = Path(x.stdout.strip())
if not dest.is_dir() or home not in dest.resolve().parents:
    dest = home
with tempfile.NamedTemporaryFile(mode="w",dir=dest,prefix=now.strftime("Deck-Report-%Y%m%d-%H%M-"),
                                 suffix=".txt",delete=False,encoding="utf-8") as file:
    file.write(body)
    saved = file.name
print("\nЗвіт збережено:",saved,flush=True)
question = ("Локальний звіт містить назви ігор та розміри папок.\n"
            "Файл: "+saved+"\n\nВідкрити сторінку завантаження на GitHub?\n"
            "Перевір позначку Private біля steam-deck-reports.\n"
            "Вибери файл звіту й натисни Commit changes.\n"
            "Скрипт самостійно нічого не надсилає.")
url = "https://github.com/sdhnik/steam-deck-reports/upload/main"
dialog = None
if shutil.which("zenity"):
    dialog = ["zenity","--text-info","--title=Deck Check · Перегляд звіту",
              "--width=780","--height=550","--ok-label=Відкрити GitHub","--cancel-label=Лише на Deck"]
    ok = subprocess.run(dialog,input=question+"\n\n"+body,text=True).returncode == 0
elif shutil.which("kdialog"):
    subprocess.run(["kdialog","--title","Deck Check","--textbox",saved,"770","470"])
    ok = subprocess.run(["kdialog","--title","Deck Check","--yesno",question]).returncode == 0
else:
    print(question+"\n"+url,flush=True)
    ok = False
    if shutil.which("xdg-open"):
        subprocess.run(["xdg-open",saved])
if ok and shutil.which("xdg-open"):
    subprocess.run(["xdg-open",url])
PYTHON
if [[ $? != 0 ]]; then
    echo 'Перевірка не завершена. Перевір наявність вільного місця.'
    read -r -p 'Enter — закрити вікно.'
    exit 1
fi
