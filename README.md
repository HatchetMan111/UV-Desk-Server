# UVDesk Helpdesk – Proxmox LXC Installer

One-Click-Installation von **UVDesk Community Helpdesk** (Open-Source-Ticket-System) als LXC-Container auf einem Proxmox-VE-Host.

- **Upstream:** [uvdesk/community-skeleton](https://github.com/uvdesk/community-skeleton) v1.1.8 (Lizenz OSL-3.0)
- **Stack:** Debian 12 · PHP 8.2-FPM · MariaDB 10.11 · Nginx · Symfony 5.4 (Composer-Build im Container)
- **Web-UI:** `http://<CT-IP>:8080` (Support Center) · Admin-Login: `http://<CT-IP>:8080/en/member/login`

## Installation

Auf dem Proxmox-Host als root ausführen (SSH-Konsole):

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh)"
```

Das Script fragt vorher nach Bestätigung (`--yes` überspringt sie). Die Installation dauert einige Minuten (Composer lädt alle Pakete im Container). Am Ende stehen **URL, Admin-E-Mail und Passwort** in der Ausgabe.

> **Wichtig:** UVDesk kennt keinen Benutzernamen – der Login ist die **E-Mail-Adresse** des Super-Admins (Standard: `admin@uvdesk.local`, Passwort wird generiert und ausgegeben).

Eigene Werte direkt mitgeben:

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh)" -- --admin-email chef@firma.local --admin-pass MeinSicheresPass123
```

## Nach der Installation

1. Im Browser auf den **Admin-Login** (`…/en/member/login`) gehen und mit E-Mail + Passwort aus der Summary einloggen.
2. Im Admin-Dashboard Firma, Support-Adresse und ggf. **SMTP-Versand** einrichten (Einstellungen → E-Mail).
3. Optional **Mailboxen** anbinden (UVDesk holt E-Mails per IMAP ab und macht Tickets daraus): Einstellungen → Mailbox → Postfach mit IMAP-Zugangsdaten anlegen.
4. Für den Mailbox-Abruf einen Cron-Job im Container eintragen (pro Mailbox-Adresse):

   ```cron
   * * * * * www-data cd /opt/uvdesk && php bin/console uvdesk:refresh-mailbox --no-interaction support@deine-domain
   ```

   Eintragen z. B. mit `pct exec <CTID> -- crontab -u www-data -e` (Cron-Dienst läuft im Debian-Template bereits).

## Modi & Optionen

| Befehl | Zweck |
|---|---|
| *(keine Angabe)* | Neu-Installation (nächste freie CT-ID) |
| `--update` | App-Code auf den gepinnten Tag aktualisieren (Datenbank & `.env` bleiben) |
| `--update --id 150` | Update eines bestimmten Containers (wenn der Hostname nicht gefunden wird) |
| `--update --reset-pass --admin-pass NEU` | Admin-Passwort neu setzen (Summary zeigt es) |
| `--status` | Service-/HTTP-Status anzeigen |
| `--uninstall` | Container löschen (mit Rückfrage, `--yes` ohne) |

| Option | Standard | Bedeutung |
|---|---|---|
| `--ram <MB>` | 3072 | RAM |
| `--disk <GB>` | 12 | Rootfs-Größe |
| `--cores <N>` | 2 | vCPUs |
| `--port <N>` | 8080 | Web-Port im Container |
| `--hostname <X>` | uvdesk | CT-Hostname |
| `--storage <X>` | auto (`local-lvm` bevorzugt) | Rootfs-Storage |
| `--admin-name <X>` | Admin | Anzeigename des Super-Admins |
| `--admin-email <X>` | admin@uvdesk.local | Login-E-Mail des Super-Admins |
| `--admin-pass <X>` | generiert | Admin-Passwort |

Der Upstream-Tag ist auf **v1.1.8** gepinnt (per `UV_TAG=v1.1.9 …` vor dem Script überschreibbar, falls es einen neueren Tag gibt).

## Fehlerdiagnose

Bei einem Fehler zeigt der Installer die vollständige Fehlerkette (Exit-Code, Zeile, letzte Logzeilen).

```bash
# Setup-Log im Container
pct exec <CTID> -- tail -n 100 /var/log/uvdesk-setup.log
# Symfony-Laufzeitlog
pct exec <CTID> -- tail -n 100 /opt/uvdesk/var/log/prod.log
# Dienste
pct exec <CTID> -- systemctl status nginx mariadb 'php8.2-fpm'
```

Häufige Ursachen:

- **„Template nicht gefunden“** – der Installer filtert immer auf die Host-Architektur und Debian 12 (PHP 8.2). Ältere CPUs/Templates sind kein Hindernis.
- **Composer bricht bei `nesbot/carbon` ab** – bekannt und im Installer abgefangen (`policy.advisories.block=false`, siehe unten).
- **Keine IP / DNS defekt im CT** – der Installer prüft DHCP und DNS separat und schreibt notfalls einen Fallback-Nameserver.

## Zwei dokumentierte Stolpersteine (im Installer abgefangen)

1. **Composer-Advisory-Blockade:** Composer ≥ 2.10 verweigert die Auflösung, weil eine Abhängigkeit des Skeletons (`nesbot/carbon`) eine Security-Advisory hat. Der Installer setzt projektlokal `policy.advisories.block=false`, damit die Installation durchläuft (lokal end-to-end verifiziert).
2. **Fixtures nur in `dev`:** Der Migrations-Wizard (`uvdesk_wizard:database:migrate`) lädt Standarddaten – das Fixtures-Bundle ist upstream aber nur für `dev`/`test` registriert. In `prod` würde die Einrichtung mit „…no commands defined in the doctrine:fixtures namespace“ abbrechen und **ohne Rollen/Admin unbrauchbar** bleiben. Der Installer führt die Migration daher mit `--env=dev` aus und stellt danach auf `prod` um (lokal verifiziert: Schema + Fixtures + Super-Admin + echter Login ins Dashboard `200`).

## Sicherheit

- Der Container ist für das **LAN** gedacht (HTTP). Für externen Zugriff einen Reverse-Proxy mit TLS davorsetzen (z. B. Nginx Proxy Manager / Traefik auf dem Host) und die UVDesk-`site_url` im Admin-UI entsprechend anpassen.
- DB- und Admin-Passwörter werden im Container unter `/root/` gespeichert (`uvdesk-admin-pass.txt`, Modus 0600). Das Admin-Passwort aus der Summary nach dem ersten Login in UVDesk ändern.

## Entwicklung / Tests

```bash
bash harness/run.sh   # Mock-Harness (73 Assertions, ohne echten PVE-Host)
```

Der Harness mockt `pct`/`pveam`/`pvesm` sowie alle In-Container-Dienste und prüft u. a. Install, Update, Passwort-Reset, DNS-Fallback, Arch-Filter und Fehlerpfade.

Offen bleibt der **Live-Lauf auf einem echten Proxmox-Host** inkl. Reboot-Test (`pct reboot <CTID>` – danach muss die App über systemd wieder da sein).
