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

## Produktiv einrichten

Nach der Installation ist UVDesk technisch fertig (Schema, Rollen und Super-Admin sind angelegt). Bis zum echten Betrieb fehlen nur noch die Einstellungen in der Oberfläche. Die Reihenfolge unten ist die sinnvolle Reihenfolge.

### 1. Einloggen und Passwort ändern

1. Admin-Login öffnen: `http://<CT-IP>:8080/en/member/login` (Login = **E-Mail**, kein Benutzername).
2. Mit den Zugangsdaten aus der Installer-Summary einloggen.
3. **Passwort sofort ändern:** oben rechts auf das eigene Profil → Profil bearbeiten (`…/en/member/profile`), neues Passwort setzen. Das generierte Passwort steht nur in der Summary und in `/root/uvdesk-admin-pass.txt` im Container.
4. Passwort vergessen? Es per Installer zurücksetzen (setzt ein neues, zeigt es in der Summary):

   ```bash
   bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh)" -- --update --reset-pass --admin-pass NEUES_PASSWORT
   ```

   (mit `--id <CTID>`, falls der Hostname nicht gefunden wird)

### 2. Sprache und Aussehen (optional)

Standard ist Englisch (`/en/…`). Für deutsche URLs/UI (`/de/…`): im Admin-Bereich unter **Branding** („Knowledgebase“/Theme) die Sprache **Deutsch** zu den Locales hinzufügen. Logo und Farben der Kundenseite werden dort ebenfalls gepflegt.

### 3. Support-E-Mail und Versand (SMTP) einrichten

Ohne diesen Schritt kann UVDesk **keine** E-Mails verschicken (keine Antwort-Mails an Kunden, keine Passwort-Mails):

1. **E-Mail-Absender festlegen:** Einstellungen → **E-Mail-Einstellungen** (`…/en/member/settings/email/settings`): Support-E-Mail-Adresse (die Adresse, von der Tickets kommen/schicken) eintragen.
2. **SMTP-Versand eintragen:** Einstellungen → **Swiftmailer** (`…/en/member/settings/swiftmailer`) → neue Mailer-Konfiguration mit den Daten deines Mailservers (Host, Port, Benutzer, Passwort, Verschlüsselung) anlegen.
3. Test: Über das Admin-Dashboard eine Testantwort auf ein Ticket schicken oder einem Kunden eine Mail über ein zweites Konto zukommen lassen — kommt die Mail an, ist der Versand ok.

Hinweis: Die `.env` im Container hat bewusst nur den Platzhalter `MAILER_DSN=null://null`. Die echte SMTP-Konfiguration speichert UVDesk selbst in der Datenbank (genau über diese Einstellungsseite) — **nicht** in der `.env` nachpflegen.

### 4. Postfach anbinden (Tickets aus E-Mails) + Cron

Damit UVDesk E-Mails in Tickets verwandelt:

1. Einstellungen → **Mailbox** (`…/en/member/settings/mailbox`) → Postfach anlegen: E-Mail-Adresse, IMAP-Server/Port, Benutzername, Passwort. Speichern.
2. UVDesk holt das Postfach nicht von alleine ab — dafür ist ein Cron-Job nötig (pro Postfach-Adresse eine Zeile):

   ```cron
   * * * * * www-data cd /opt/uvdesk && php bin/console uvdesk:refresh-mailbox --no-interaction support@deine-domain
   ```

   Eintragen auf dem Host:

   ```bash
   pct exec <CTID> -- crontab -u www-data -e
   ```

   Der Installer installiert das Paket `cron` mit; läuft der Dienst nicht, hilft `pct exec <CTID> -- systemctl enable --now cron` (Cron läuft als Systemdienst, die Zeile selbst läuft als `www-data`).
3. Test: Probemail an die Postfach-Adresse schicken und eine Minute warten — ein neues Ticket muss im Admin-Dashboard auftauchen. Klappt es nicht, steht die Ursache in `pct exec <CTID> -- tail -n 50 /opt/uvdesk/var/log/prod.log`.

### 5. Team aufbauen

- **Weitere Mitarbeiter:** **Agents** (`…/en/member/agents`) → „Agent erstellen“: Name, E-Mail, Passwort, Rolle (Agent / Admin / Super-Admin). Jede Person bekommt ihre eigene Adresse — nicht alle mit dem Admin-Konto arbeiten.
- **Teams:** **Teams** (`…/en/member/teams`) für Gruppen (z. B. „Support“, „Technik“); Tickets lassen sich dann einem Team statt einer Person zuweisen.
- **Kunden:** **Customers** (`…/en/member/customers`), falls Kundenkonten gepflegt werden sollen. Kunden können sich aber auch selbst über das Portal registrieren/anmelden (`…/en/customer/login`).

### 6. Arbeiten mit Tickets (Grundlagen)

- Neue Tickets haben sinnvolle Standardwerte (Typ „Support“, Status „Offen“, Priorität „Niedrig“). Beim Erstellen/Bearbeiten lassen sich Typ, Status, Priorität, Zuständiger und Team setzen.
- **Gespeicherte Antworten** (Standardtexte) und **E-Mail-Vorlagen** stehen im Menü **Templates** — wer oft denselben Text schickt, legt ihn einmal als gespeicherte Antwort an.
- **Workflows** (`…/en/member/workflows`): kleine Automationen („Wenn ein neues Ticket reinkommt, dann setze Priorität …“ / weise Team X zu). Optional, aber für den Alltag praktisch.

### 7. Kundenportal testen

1. `http://<CT-IP>:8080/en/customer/create-ticket` öffnen (funktioniert ohne Login) und ein Test-Ticket absenden.
2. Im Admin-Login muss das Ticket unter den Tickets auftauchen.
3. Die öffentliche Seite `http://<CT-IP>:8080/` ist die Knowledgebase (Support Center) — dort kommen später die Hilfeartikel rein.

### 8. Erreichbar machen (LAN oder mit eigener Adresse + HTTPS)

**Nur im LAN:** Es reicht, die CT-IP zu verwenden — nichts weiter nötig.

**Mit eigener Adresse / von außen:** Der Container spricht nur HTTP. -> Für den Produktivbetrieb einen Reverse-Proxy mit TLS davorsetzen (z. B. Nginx Proxy Manager, Traefik oder Caddy auf dem Proxmox-Host oder einem zweiten CT) und die Adresse (z. B. `support.example.de`) auf `<CT-IP>:8080` zeigen lassen.

Danach eine Anpassung im Container nicht vergessen — UVDesk baut Links (in E-Mails, Mailbox-Abruf) mit dieser Adresse:

```bash
pct exec <CTID> -- sed -i "s|site_url:.*|site_url: 'support.example.de'|" /opt/uvdesk/config/packages/uvdesk.yaml
pct exec <CTID> -- runuser -u www-data -- php /opt/uvdesk/bin/console cache:clear --env=prod --no-debug
```

(`site_url` steht upstream auf `localhost:8000`; im LAN-Betrieb ohne Domain kannst du den Wert unverändert lassen.)

### 9. Betrieb: Backup, Update, Logs

**Backup** — am einfachsten der ganze Container:

```bash
vzdump <CTID> --mode snapshot
```

Alternativ nur die App (Datenbank + Dateien):

```bash
pct exec <CTID> -- mysqldump uvdesk > /root/uvdesk-db.sql
pct exec <CTID> -- tar czf /root/uvdesk-app.tgz --exclude=vendor --exclude=var/cache -C /opt uvdesk
```

**Update:** Einfach den Einzeiler mit `--update` erneut ausführen (Code wird auf den gepinnten Tag gebracht, Datenbank wird migriert, die `.env` bleibt erhalten). Vorher Backup ziehen.

**Logs:** Setup-Log `/var/log/uvdesk-setup.log`, Laufzeitlog `/opt/uvdesk/var/log/prod.log` (beide im Container, per `pct exec <CTID> -- tail …` lesbar).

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
| `--hostname <X>` | uv-email-desk | CT-Hostname (Anzeigename in Proxmox) |
| `--storage <X>` | auto (`local-lvm` bevorzugt) | Rootfs-Storage |
| `--admin-name <X>` | Admin | Anzeigename des Super-Admins |
| `--admin-email <X>` | admin@uvdesk.local | Login-E-Mail des Super-Admins |
| `--admin-pass <X>` | generiert | Admin-Passwort |

Der Upstream-Tag ist auf **v1.1.8** gepinnt (per `UV_TAG=v1.1.9 …` vor dem Script überschreibbar, falls es einen neueren Tag gibt).

> **Bestehende Container umbenennen:** Der Standard-Hostname heißt jetzt `uv-email-desk`. Ein bereits installierter CT (z. B. aus Lauf 1 mit `uvdesk`) behält seinen Namen — umbenennen mit `pct set <CTID> --hostname uv-email-desk`. `--update` danach ohne `--id` möglich, oder jederzeit mit `--id <CTID>`.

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
bash harness/run.sh   # Mock-Harness (79 Assertions, ohne echten PVE-Host)
```

Der Harness mockt `pct`/`pveam`/`pvesm` sowie alle In-Container-Dienste und prüft u. a. Install, Update, Passwort-Reset, DNS-Fallback, Arch-Filter und Fehlerpfade.

Offen bleibt der **Live-Lauf auf einem echten Proxmox-Host** inkl. Reboot-Test (`pct reboot <CTID>` – danach muss die App über systemd wieder da sein).
