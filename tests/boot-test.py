#!/usr/bin/env python3
"""
Test de démarrage : lance l'ISO en mode live dans QEMU (KVM), ouvre un shell
root de debug sur le port série (systemd.debug_shell) et exécute des commandes
de diagnostic. Aucune interaction humaine.
Usage : boot-test.py <iso> <vmlinuz> <initrd> <rapport.txt> [desktop|server]
"""
import os, socket, subprocess, sys, time

iso, kernel, initrd, report = sys.argv[1:5]
profile = sys.argv[5] if len(sys.argv) > 5 else "desktop"
sock_path = "/tmp/devsecos-serial.sock"
mon_path = "/tmp/devsecos-mon.sock"
for p in (sock_path, mon_path):
    if os.path.exists(p):
        os.remove(p)

append = (f"boot=live components quiet hostname=devsecos-{profile} username=secops "
          "locales=fr_FR.UTF-8 keyboard-layouts=fr timezone=Europe/Paris "
          "console=tty0 console=ttyS0,115200 systemd.debug_shell=ttyS0 "
          "systemd.mask=serial-getty@ttyS0.service")
cmd = ["qemu-system-x86_64", "-enable-kvm", "-m", "4096", "-smp", "2", "-cpu", "host",
       "-cdrom", iso, "-kernel", kernel, "-initrd", initrd, "-append", append,
       "-nic", "user,model=virtio-net-pci", "-vga", "virtio", "-display", "none",
       "-serial", f"unix:{sock_path},server,nowait",
       "-monitor", f"unix:{mon_path},server,nowait"]
print("QEMU:", " ".join(cmd), flush=True)
vm = subprocess.Popen(cmd)

s = None
for _ in range(60):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.connect(sock_path); break
    except OSError:
        time.sleep(1)
if s is None:
    sys.exit("série inaccessible")
s.settimeout(1.0)

log = []
def read_for(seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            data = s.recv(65536)
            if data:
                txt = data.decode("utf-8", "replace"); log.append(txt); sys.stdout.write(txt); sys.stdout.flush()
        except socket.timeout:
            pass

def screendump(name):
    try:
        m = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); m.connect(mon_path)
        m.sendall(f"screendump /tmp/{name}.ppm\n".encode()); time.sleep(2); m.close()
    except OSError as e:
        print("screendump:", e)

print("\n=== Démarrage : attente 150 s ===", flush=True)
read_for(90)
screendump("screen-090s")
read_for(60)
screendump("screen-150s")

COMMANDS = r"""
export TERM=dumb PAGER=cat SYSTEMD_PAGER=cat
echo '#### systemd'; systemctl is-system-running; systemctl --failed --no-pager --plain
echo '#### cmdline'; cat /proc/cmdline
echo '#### utilisateur'; getent passwd secops user; getent shadow secops user | awk -F: '{print $1, substr($2,1,4) "...", "len=" length($2)}'
echo '#### libcrypt / pam'; ls -l /usr/lib/x86_64-linux-gnu/libcrypt.so* ; grep -v '^#' /etc/pam.d/common-auth | grep .
echo '#### live-config'; dpkg -l live-config live-config-systemd user-setup 2>/dev/null | tail -3; systemctl status live-config --no-pager --plain | head -15
echo '#### live log'; ls -la /var/log/live 2>&1; tail -60 /var/log/live/config.log 2>&1
echo '#### journal live-config'; journalctl -b --no-pager -o cat -u live-config | tail -40
echo '#### etc/live'; ls /etc/live/config.conf.d 2>&1; cat /etc/live/config.conf.d/* 2>&1; ls /lib/live/config | head -80
echo '#### gdm'; grep -v '^#' /etc/gdm3/daemon.conf | grep . ; journalctl -b --no-pager -o cat -u gdm | tail -15
echo '#### réseau'; nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev status; ip -br a; cat /etc/network/interfaces 2>&1; ls /etc/network/interfaces.d 2>&1; ls /etc/NetworkManager/system-connections 2>&1; journalctl -b --no-pager -o cat -u NetworkManager | grep -iE 'fail|error|warn|activat' | tail -25
echo '#### session'; loginctl list-sessions --no-legend; ps -eo user,pid,args | grep -E 'gnome-shell|gnome-session|Xwayland' | grep -v grep
echo '#### shell journal'; journalctl -b --no-pager -o cat _UID=1000 | grep -iE 'gnome-shell|JS ERROR|extension|Gjs|St\.|theme|css|warning' | tail -60
echo '#### extensions'; ls /usr/share/gnome-shell/extensions/; sudo -u secops DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus gnome-extensions list --enabled 2>&1; sudo -u secops DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus gsettings get org.gnome.shell enabled-extensions 2>&1
echo '#### ufw'; ufw status verbose 2>&1 | head
echo '#### erreurs boot'; journalctl -b -p err --no-pager -o cat | tail -40
echo '#### FIN'
"""

def read_until(marker, timeout):
    end = time.time() + timeout
    while time.time() < end:
        if marker in "".join(log)[-200000:]:
            return True
        read_for(1)
    return False

# Attendre l'invite du shell de debug avant d'envoyer quoi que ce soit
for _ in range(10):
    s.sendall(b"\n")
    if read_until("root@", 15):
        break
s.sendall(b"stty -echo; bind 'set enable-bracketed-paste off' 2>/dev/null; PS1='# '\n"); read_for(3)

for i, line in enumerate(COMMANDS.strip().splitlines()):
    marker = f"__FIN_{i}__"
    s.sendall((line + f" ; echo {marker}\n").encode())
    read_until(marker + "\r\n", 60) or read_until(marker + "\n", 5)

out = "".join(log)
start = out.find("#### systemd")
with open(report, "w") as f:
    f.write(out[start:] if start >= 0 else out[-20000:])

# capture d'écran (monitor) pour l'artefact
try:
    m = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); m.connect(mon_path)
    m.sendall(b"screendump /tmp/screen.ppm\n"); time.sleep(2); m.close()
except OSError:
    pass
vm.terminate()
print("\n=== Rapport écrit :", report)

# ---- Verdict ----
body = open(report).read()
checks = [
    ("compte live secops créé", "secops:x:" in body),
    ("pas de conflit de GID", "already in use" not in body),
    ("connexion automatique possible", "could not identify user" not in body),
    ("réseau connecté", profile != "desktop" or ":connected:" in body.replace("\x1b[32m", "").replace("\x1b[0m", "")),
]
fails = [n for n, ok in checks if not ok]
summary = "\n".join(("✅ " if ok else "❌ ") + n for n, ok in checks)
with open(report, "a") as f:
    f.write("\n#### VERDICT\n" + summary + "\n")
print(summary)
sys.exit(1 if fails else 0)
