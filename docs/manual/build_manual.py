#!/usr/bin/env python3
"""
Generates docs/Adlos_Anleitung.pdf for the Adlos Messenger app (v1.0.11)
using screenshots from store_assets/ and headless Google Chrome (--print-to-pdf).
"""
import base64
import io
import subprocess
from pathlib import Path
from PIL import Image

MANUAL_DIR = Path(__file__).resolve().parent
DOCS_DIR = MANUAL_DIR.parent
REPO_ROOT = DOCS_DIR.parent
ASSETS_DIR = REPO_ROOT / "store_assets"
OUT_HTML = MANUAL_DIR / "manual.html"
OUT_PDF = DOCS_DIR / "Adlos_Anleitung.pdf"
CHROME_BIN = "/usr/bin/google-chrome"

VERSION = "v1.0.22"
DATE_STR = "Dezember 2026"


def img_uri(filename: str, max_width: int = 900) -> str:
    """Load PNG from store_assets, downscale cleanly for crisp & lean PDF embedding."""
    p = ASSETS_DIR / filename
    im = Image.open(p)
    if im.size[0] > max_width:
        nh = int(im.size[1] * max_width / im.size[0])
        im = im.resize((max_width, nh), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, format="PNG", optimize=True)
    return "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode("ascii")


def phone_pair(file1: str, cap1: str, file2: str, cap2: str, max_h: str = "102mm") -> str:
    return f"""
    <div class="phone-row">
      <figure class="phone-card">
        <div class="phone-frame"><img src="{img_uri(file1, 620)}" alt="{cap1}" style="max-height:{max_h};"></div>
        <figcaption>{cap1}</figcaption>
      </figure>
      <figure class="phone-card">
        <div class="phone-frame"><img src="{img_uri(file2, 620)}" alt="{cap2}" style="max-height:{max_h};"></div>
        <figcaption>{cap2}</figcaption>
      </figure>
    </div>
    """


def single_shot(filename: str, caption: str, max_h: str = "92mm", width_px: int = 1000) -> str:
    return f"""
    <figure class="shot">
      <img src="{img_uri(filename, width_px)}" alt="{caption}" style="max-height:{max_h};">
      <figcaption>{caption}</figcaption>
    </figure>
    """


E2EE_SVG = """
<svg viewBox="0 0 820 190" xmlns="http://www.w3.org/2000/svg" style="width:100%;height:auto;display:block;">
  <defs>
    <marker id="ar" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="#0891b2"/>
    </marker>
  </defs>
  <rect x="10" y="20" width="205" height="150" rx="14" fill="#ecfeff" stroke="#0891b2" stroke-width="1.8"/>
  <text x="112" y="46" text-anchor="middle" font-size="12.5" font-weight="700" fill="#155e75">Dein Adlos Gerät</text>
  <text x="24" y="72" font-size="10" fill="#1e293b">• Lokale SQLite-Datenbank</text>
  <text x="24" y="90" font-size="10" fill="#1e293b">• Hardware SecureKeyStore</text>
  <text x="24" y="108" font-size="10" fill="#1e293b">• AES-256-GCM (v2) lokal</text>
  <text x="24" y="126" font-size="10" fill="#1e293b">• Keine Telefonnummer</text>
  <text x="24" y="144" font-size="10" fill="#1e293b">• QR-Einweg-Handshake</text>

  <line x1="220" y1="95" x2="294" y2="95" stroke="#0891b2" stroke-width="2.2" marker-start="url(#ar)" marker-end="url(#ar)"/>
  <text x="257" y="82" text-anchor="middle" font-size="9.5" font-weight="700" fill="#0e7490">Chiffretext</text>
  <text x="257" y="112" text-anchor="middle" font-size="9" fill="#475569">AES-256-GCM</text>

  <rect x="300" y="34" width="210" height="122" rx="14" fill="#f8fafc" stroke="#64748b" stroke-width="1.6"/>
  <text x="405" y="60" text-anchor="middle" font-size="12.5" font-weight="700" fill="#0f172a">Ephemeres Relay (PocketBase)</text>
  <text x="405" y="82" text-anchor="middle" font-size="9.8" fill="#334155">Standard-Relay oder Self-Hosted</text>
  <text x="405" y="101" text-anchor="middle" font-size="9.8" fill="#334155">Löscht 1:1-Nachrichten nach Empfang</text>
  <text x="405" y="120" text-anchor="middle" font-size="9.8" fill="#334155">Gruppen-Nachrichten: max. 24h TTL</text>
  <text x="405" y="139" text-anchor="middle" font-size="9.8" fill="#0e7490" font-weight="700">Zero-Knowledge FCM Wecksignal</text>

  <line x1="515" y1="95" x2="589" y2="95" stroke="#0891b2" stroke-width="2.2" marker-start="url(#ar)" marker-end="url(#ar)"/>
  <text x="552" y="82" text-anchor="middle" font-size="9.5" font-weight="700" fill="#0e7490">Chiffretext</text>
  <text x="552" y="112" text-anchor="middle" font-size="9" fill="#475569">kein Klartext</text>

  <rect x="595" y="20" width="215" height="150" rx="14" fill="#f0fdf4" stroke="#16a34a" stroke-width="1.8"/>
  <text x="702" y="46" text-anchor="middle" font-size="12.5" font-weight="700" fill="#166534">Kontakt / Gruppe / Dienst</text>
  <text x="610" y="72" font-size="10" fill="#1e293b">• Familie &amp; Team (Handy/Web)</text>
  <text x="610" y="90" font-size="10" fill="#1e293b">• Adlos Work (Büro &amp; Baustelle)</text>
  <text x="610" y="108" font-size="10" fill="#1e293b">• Home Assistant (adloshacs)</text>
  <text x="610" y="126" font-size="10" fill="#1e293b">• Lokale KI / MCP / n8n</text>
  <text x="610" y="144" font-size="10" fill="#1e293b">• HD P2P Calls (WebRTC)</text>
</svg>
"""

CSS = """
@page {
  size: A4 portrait;
  margin: 15.5mm 15mm 16mm 15mm;
  @top-left {
    content: "Adlos Messenger – Offizielles Benutzerhandbuch";
    font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
    font-size: 8pt;
    color: #64748b;
  }
  @top-right {
    content: "Version """ + VERSION + """";
    font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
    font-size: 8pt;
    color: #64748b;
  }
  @bottom-left {
    content: "github.com/gatzo23/Adlos · adlos.de · AES-256-GCM E2EE";
    font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
    font-size: 8pt;
    color: #94a3b8;
  }
  @bottom-right {
    content: "Seite " counter(page) " von " counter(pages);
    font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
    font-size: 8pt;
    font-weight: 600;
    color: #475569;
  }
}
@page :first {
  margin: 0;
  @top-left { content: none; }
  @top-right { content: none; }
  @bottom-left { content: none; }
  @bottom-right { content: none; }
}
* { box-sizing: border-box; }
body {
  margin: 0;
  font-family: system-ui, -apple-system, 'Segoe UI', Roboto, 'Noto Sans', sans-serif;
  font-size: 9.3pt;
  line-height: 1.46;
  color: #1e293b;
  background: #ffffff;
}
.cover {
  height: 297mm;
  width: 210mm;
  padding: 22mm 20mm 20mm 20mm;
  background: linear-gradient(155deg, #07121b 0%, #0d2b3e 52%, #0891b2 100%);
  color: #ffffff;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  page-break-after: always;
  position: relative;
  overflow: hidden;
}
.cover-top { display: flex; align-items: center; justify-content: space-between; }
.cover-badge {
  display: inline-block;
  padding: 5px 14px;
  border-radius: 999px;
  background: rgba(255,255,255,0.14);
  border: 1px solid rgba(255,255,255,0.28);
  font-size: 9pt;
  font-weight: 700;
  letter-spacing: 0.04em;
  text-transform: uppercase;
}
.cover-icon {
  width: 56px; height: 56px; border-radius: 14px;
  box-shadow: 0 8px 20px rgba(0,0,0,0.35);
}
.cover h1 {
  font-size: 32pt;
  line-height: 1.1;
  margin: 10mm 0 4.5mm;
  font-weight: 800;
  letter-spacing: -0.02em;
}
.cover-sub {
  font-size: 12.2pt;
  line-height: 1.48;
  color: #cffafe;
  max-width: 162mm;
  margin: 0 0 8mm;
}
.cover-hero {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 10px;
  align-items: center;
  margin: 2mm 0 8mm;
}
.cover-phone {
  background: #0b1622;
  border: 2px solid rgba(255,255,255,0.22);
  border-radius: 14px;
  padding: 4px;
  box-shadow: 0 12px 28px rgba(0,0,0,0.4);
}
.cover-phone img { width: 100%; height: auto; display: block; border-radius: 10px; max-height: 108mm; object-fit: cover; object-position: top; }
.cover-pillars {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 8px;
}
.cover-pillar {
  background: rgba(255,255,255,0.1);
  border: 1px solid rgba(255,255,255,0.2);
  border-radius: 9px;
  padding: 8px 10px;
  font-size: 8.5pt;
  line-height: 1.35;
}
.cover-pillar strong { display: block; font-size: 9.3pt; margin-bottom: 2px; color: #fff; }
.cover-footer {
  display: flex;
  justify-content: space-between;
  align-items: flex-end;
  border-top: 1px solid rgba(255,255,255,0.22);
  padding-top: 5mm;
  font-size: 8.8pt;
  color: #a5f3fc;
}
.page-break { page-break-before: always; }
h1.ch {
  font-size: 16.8pt;
  color: #0f172a;
  margin: 0 0 3.2mm;
  padding-bottom: 2mm;
  border-bottom: 2.5px solid #0891b2;
  letter-spacing: -0.015em;
  page-break-after: avoid;
}
.ch-num { color: #0891b2; font-weight: 800; margin-right: 6px; }
h2 { font-size: 11.5pt; color: #0e7490; margin: 4.2mm 0 1.8mm; page-break-after: avoid; }
h3 { font-size: 10pt; color: #0f172a; margin: 3.2mm 0 1.2mm; page-break-after: avoid; }
p { margin: 0 0 2.3mm; }
ul, ol { margin: 0 0 2.6mm; padding-left: 5.2mm; }
li { margin-bottom: 1mm; }
code {
  font-family: ui-monospace, 'SFMono-Regular', Menlo, Consolas, monospace;
  font-size: 8.5pt;
  background: #f1f5f9;
  color: #0f172a;
  padding: 1px 4px;
  border-radius: 4px;
  border: 1px solid #e2e8f0;
}
pre {
  background: #0f172a;
  color: #f8fafc;
  padding: 3.2mm 4.2mm;
  border-radius: 7px;
  font-family: ui-monospace, 'SFMono-Regular', Menlo, Consolas, monospace;
  font-size: 8.2pt;
  line-height: 1.44;
  margin: 2.2mm 0 3.2mm;
  page-break-inside: avoid;
}
pre code { background: transparent; color: inherit; padding: 0; border: none; }
.toc-grid { display: grid; grid-template-columns: 1fr; gap: 2.2mm; margin-top: 3mm; }
.toc-item {
  display: flex; align-items: baseline; gap: 3mm;
  padding: 2.4mm 3.5mm; border-radius: 7px;
  background: #f8fafc; border: 1px solid #e2e8f0;
  page-break-inside: avoid;
}
.toc-num {
  width: 24px; height: 24px; border-radius: 6px;
  background: #0891b2; color: #fff; font-weight: 700; font-size: 9pt;
  display: inline-flex; align-items: center; justify-content: center; flex-shrink: 0;
}
.toc-title { font-weight: 700; color: #0f172a; font-size: 10pt; }
.toc-desc { color: #64748b; font-size: 8.7pt; margin-top: 1px; }

.phone-row {
  display: grid;
  grid-template-columns: repeat(2, 1fr);
  gap: 5mm;
  margin: 3mm 0 3.8mm;
  page-break-inside: avoid;
}
.phone-card {
  margin: 0;
  background: #f8fafc;
  border: 1px solid #cbd5e1;
  border-radius: 10px;
  padding: 2.5mm;
  text-align: center;
}
.phone-frame {
  display: inline-block;
  background: #0b1622;
  padding: 3px;
  border-radius: 12px;
  box-shadow: 0 4px 14px rgba(15,23,42,0.18);
}
.phone-frame img {
  display: block;
  width: auto;
  max-width: 100%;
  border-radius: 9px;
  object-fit: contain;
}
.phone-card figcaption {
  margin-top: 2mm;
  font-size: 8.2pt;
  color: #475569;
  font-weight: 600;
}
figure.shot {
  margin: 2.8mm 0 3.6mm;
  padding: 2.2mm;
  background: #f8fafc;
  border: 1px solid #cbd5e1;
  border-radius: 9px;
  text-align: center;
  page-break-inside: avoid;
}
figure.shot img {
  max-width: 100%;
  height: auto;
  object-fit: contain;
  border-radius: 6px;
  display: block;
  margin: 0 auto;
}
figure.shot figcaption { margin-top: 1.8mm; font-size: 8.2pt; color: #475569; font-weight: 600; }
.diagram-box {
  margin: 2.8mm 0 3.6mm;
  padding: 2.5mm;
  background: #fff;
  border: 1px solid #cbd5e1;
  border-radius: 9px;
  page-break-inside: avoid;
}
.callout {
  padding: 3mm 4mm;
  border-radius: 7px;
  margin: 2.8mm 0 3.4mm;
  border-left: 4px solid #0891b2;
  background: #ecfeff;
  font-size: 9pt;
  page-break-inside: avoid;
}
.callout.tip { border-left-color: #16a34a; background: #f0fdf4; }
.callout.warn { border-left-color: #d97706; background: #fffbeb; }
.callout > strong:first-child { display: block; margin-bottom: 1mm; color: #0f172a; }
.card-grid { display: grid; grid-template-columns: repeat(2, 1fr); gap: 3mm; margin: 2.8mm 0 3.6mm; }
.mini-card {
  border: 1px solid #e2e8f0; border-radius: 8px; padding: 2.8mm 3.4mm; background: #f8fafc;
  page-break-inside: avoid;
}
.mini-card h4 { margin: 0 0 1mm; font-size: 9.5pt; color: #0e7490; }
.mini-card p { margin: 0; font-size: 8.7pt; color: #334155; }
table { width: 100%; border-collapse: collapse; margin: 2.5mm 0 3.6mm; font-size: 8.7pt; page-break-inside: avoid; }
thead th { background: #0e7490; color: #fff; font-weight: 700; text-align: left; padding: 2.2mm 2.8mm; }
tbody td { padding: 2mm 2.8mm; border-bottom: 1px solid #e2e8f0; vertical-align: top; }
tbody tr:nth-child(even) { background: #f8fafc; }
"""

HTML = f"""<!doctype html>
<html lang="de">
<head>
  <meta charset="utf-8">
  <title>Adlos Messenger – Offizielles Benutzerhandbuch ({VERSION})</title>
  <style>{CSS}</style>
</head>
<body>

<!-- ==================== DECKBLATT ==================== -->
<section class="cover">
  <div>
    <div class="cover-top">
      <span class="cover-badge">Offizielle Dokumentation · {VERSION}</span>
      <img class="cover-icon" src="{img_uri('app_icon_512x512_playstore.png', 256)}" alt="Adlos Icon">
    </div>
    <h1>Adlos Messenger<br>Benutzerhandbuch</h1>
    <p class="cover-sub">
      Private Kommunikation, HD-Calls, On-Device PDF-Scanner, Adlos Work &amp; die offene
      Smart-Home- und KI-Schnittstelle – 100 % Ende-zu-Ende-verschlüsselt ohne Telefonnummer.
    </p>
    <div class="cover-hero">
      <div class="cover-phone"><img src="{img_uri('01_home.png', 480)}" alt="Adlos Startseite"></div>
      <div class="cover-phone"><img src="{img_uri('04_attachment_menu.png', 480)}" alt="Adlos Chat und Anhänge"></div>
      <div class="cover-phone"><img src="{img_uri('07b_app_settings_security.png', 480)}" alt="Adlos Sicherheit"></div>
    </div>
    <div class="cover-pillars">
      <div class="cover-pillar">
        <strong>🔒 AES-256-GCM (v2)</strong>
        Authentifizierte Ende-zu-Ende-Verschlüsselung, SecureKeyStore &amp; Zero-Knowledge-Relay.
      </div>
      <div class="cover-pillar">
        <strong>📞 HD-Calls &amp; PDF-Scan</strong>
        WebRTC-Telefonie über den Sperrbildschirm, mehrseitiger PDF-Scanner &amp; Aufgaben-Sync.
      </div>
      <div class="cover-pillar">
        <strong>🔌 Smart Home &amp; Work</strong>
        Nahtlose Anbindung an Home Assistant, Adlos Work, lokale KI &amp; eigene Bots per QR-Code.
      </div>
    </div>
  </div>
  <div class="cover-footer">
    <div>
      <strong>Repository:</strong> github.com/gatzo23/Adlos<br>
      <strong>Plattformen:</strong> Android · iOS · Linux · Windows · macOS · Web (web.adlos.de)
    </div>
    <div style="text-align:right;">
      <strong>Stand:</strong> {DATE_STR}<br>
      <strong>App-Version:</strong> {VERSION}
    </div>
  </div>
</section>

<!-- ==================== INHALTSVERZEICHNIS ==================== -->
<h1 class="ch"><span class="ch-num">0</span>Inhaltsverzeichnis</h1>
<p>Diese Anleitung erklärt verständlich alle Funktionen und Bedienschritte des <strong>Adlos Messengers</strong> auf Smartphone, Desktop und im Browser.</p>
<div class="toc-grid">
  <div class="toc-item"><span class="toc-num">1</span><div><div class="toc-title">Überblick, Verschlüsselung &amp; Ephemeres Relay</div><div class="toc-desc">Wie AES-256-GCM (v2), Zero-Knowledge-Relay und Zero-Knowledge-Push zusammenarbeiten</div></div></div>
  <div class="toc-item"><span class="toc-num">2</span><div><div class="toc-title">Installation, Erststart &amp; Startbildschirm</div><div class="toc-desc">Sofort startklar ohne Telefonnummer, Chatliste &amp; verschlüsselte „Notizen an mich“</div></div></div>
  <div class="toc-item"><span class="toc-num">3</span><div><div class="toc-title">Kontakte koppeln &amp; Gruppen (Multi-Admin)</div><div class="toc-desc">3-Sekunden-QR-Code-Austausch, Gruppen anlegen, mehrere Admins &amp; sauberes Auflösen</div></div></div>
  <div class="toc-item"><span class="toc-num">4</span><div><div class="toc-title">Chats, Medien, On-Device PDF-Scanner &amp; Aufgaben</div><div class="toc-desc">Fotos, Videos, Sprachnotizen, PDF-Dokumentenscanner, Aufgaben-Karten &amp; Standort</div></div></div>
  <div class="toc-item"><span class="toc-num">5</span><div><div class="toc-title">HD Sprach- &amp; Videoanrufe (WebRTC)</div><div class="toc-desc">Verschlüsselte P2P-Calls, Vollbild-Anrufe über den Sperrbildschirm &amp; TURN-Server</div></div></div>
  <div class="toc-item"><span class="toc-num">6</span><div><div class="toc-title">Sicherheit: Biometrie, Raum-PIN &amp; Notfall-PIN (Duress)</div><div class="toc-desc">App-Sperre, einzelne Chats absichern und diskrete Sofort-Löschung im Notfall</div></div></div>
  <div class="toc-item"><span class="toc-num">7</span><div><div class="toc-title">Adlos Web &amp; Desktop (Split-View &amp; 1-Tap QR-Kopplung)</div><div class="toc-desc">Browser-/Desktop-Kopplung, ephemere Sitzung &amp; verschlüsselte Gerätesynchronisation</div></div></div>
  <div class="toc-item"><span class="toc-num">8</span><div><div class="toc-title">Adlos Work in der App (Baustelle &amp; Team)</div><div class="toc-desc">Stille Stempel-Leiste, „Schließen“-Button, QR-Web-Login &amp; Beleg-Workflow</div></div></div>
  <div class="toc-item"><span class="toc-num">9</span><div><div class="toc-title">Self-Hosting, Server-Umzug &amp; Offene Schnittstelle</div><div class="toc-desc">Eigener PocketBase-Server, Föderation, 5er-Ökosystem &amp; eigene Bots anbinden</div></div></div>
  <div class="toc-item"><span class="toc-num">10</span><div><div class="toc-title">Fehlerbehebung &amp; Häufige Fragen (FAQ)</div><div class="toc-desc">Push-Wecksignale, Kamerazugriff, Web-Sync und Verbindungsprüfung</div></div></div>
</div>

<!-- ==================== KAPITEL 1 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">1</span>Überblick, Verschlüsselung &amp; Ephemeres Relay</h1>
<p>
  <strong>Adlos</strong> ist ein privatsphäre-fokussierter <strong>Ende-zu-Ende-verschlüsselter Messenger</strong> ohne Telefonnummer,
  ohne zentrales Nutzerverzeichnis und ohne dauerhafte Cloud-Speicherung. Alle Chats, Medien, Sprachnotizen und Aufgaben werden
  ausschließlich lokal auf deinem Gerät gespeichert.
</p>
<div class="diagram-box">{E2EE_SVG}</div>

<h2>Wie deine Daten geschützt werden</h2>
<div class="card-grid">
  <div class="mini-card">
    <h4>🔐 AES-256-GCM (Protokoll v2)</h4>
    <p>Jede Nachricht und Datei wird vor dem Versand lokal authentifiziert verschlüsselt (mit zufälligem Nonce/IV). Raumschlüssel liegen im geschützten Gerätespeicher (<code>SecureKeyStore</code>) und verlassen deine Geräte niemals im Klartext.</p>
  </div>
  <div class="mini-card">
    <h4>🧹 Ephemerer Briefkasten</h4>
    <p>Der PocketBase-Server fungiert nur als flüchtiges Relay: 1:1-Nachrichten werden direkt nach dem Empfang wieder gelöscht, Gruppennachrichten verfallen automatisch nach spätestens 24 Stunden.</p>
  </div>
  <div class="mini-card">
    <h4>⚡ Zero-Knowledge Push</h4>
    <p>Über anonyme FCM-Topics weckt das Relay dein Android-Smartphone in 1–2 Sekunden auf – ohne Nachrichtentext, Absendername oder Bilder an Google zu übertragen.</p>
  </div>
  <div class="mini-card">
    <h4>🌐 Out-of-the-Box &amp; Föderation</h4>
    <p>Standardmäßig ist das Adlos-Relay vorkonfiguriert. Du kannst aber jederzeit deinen eigenen PocketBase-Server eintragen – Kontakte auf verschiedenen Servern chatten nahtlos miteinander.</p>
  </div>
</div>

<!-- ==================== KAPITEL 2 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">2</span>Installation, Erststart &amp; Startbildschirm</h1>
<h2>2.1 Installation &amp; Einrichtung in 30 Sekunden</h2>
<ol>
  <li>Installiere <strong>Adlos</strong> auf deinem Smartphone (Android APK / Play Store oder iOS) bzw. öffne im Browser <code>web.adlos.de</code>.</li>
  <li>Beim ersten Start wählst du lediglich deinen gewünschten <strong>Anzeigenamen</strong> (z. B. <em>Max</em>) – eine Telefonnummer oder E-Mail-Adresse ist nicht erforderlich.</li>
  <li>Adlos generiert sofort lokal deine eindeutige kryptografische Kontakt-ID und öffnet die Chat-Übersicht.</li>
</ol>

{phone_pair("01_home.png", "Abb. 1: Startbildschirm mit „Notizen an mich“, Kontakten, Diensten sowie den Buttons zum Hinzufügen von Kontakten & Gruppen.", "09_notes_chat.png", "Abb. 2: Privater verschlüsselter Chat „Notizen an mich“ für Links, Fotos und schnelle Gedanken (synchronisiert auch mit Adlos Web).", "104mm")}

<h2>2.2 Navigation auf dem Startbildschirm</h2>
<ul>
  <li><strong>Notizen an mich (ganz oben):</strong> Dein persönlicher, Ende-zu-Ende-verschlüsselter Notiz-Chat – ideal zum Übertragen von Fotos, Texten und Dateien zwischen Smartphone und PC.</li>
  <li><strong>🔄 Synchronisieren (oben rechts):</strong> Ruft auf Wunsch sofort ausstehende Nachrichten ab.</li>
  <li><strong>⚙️ Einstellungen &amp; Startbildschirm-Sprachwahl (18 Sprachen – Europa-Paket):</strong> Profilbild, App-Sprache (<strong>🇩🇪 Deutsch, 🇬🇧 Englisch, 🇹🇷 Türkisch, 🇦🇱 Albanisch, 🇸🇦 Arabisch, 🇫🇷 Französisch, 🇪🇸 Spanisch, 🇮🇹 Italienisch, 🇵🇱 Polnisch, 🇨🇿 Tschechisch, 🇸🇰 Slowakisch, 🇳🇱 Niederländisch, 🇵🇹 Portugiesisch, 🇷🇴 Rumänisch, 🇭🇷 Kroatisch, 🇭🇺 Ungarisch, 🇧🇬 Bulgarisch &amp; 🇺🇦 Ukrainisch</strong> – direkt auf dem Startbildschirm &amp; in den Einstellungen wählbar, 100 % deckungsgleich mit Adlos Work), PocketBase-Server, TURN-Server, Biometrie-Sperre und Web-/Gerätesynchronisation.</li>
  <li><strong>Unten links / rechts:</strong> <strong>Kontakt hinzufügen</strong> (QR-Code scannen oder eigenen Code zeigen) und <strong>Gruppe hinzufügen</strong>.</li>
</ul>

<!-- ==================== KAPITEL 3 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">3</span>Kontakte koppeln &amp; Gruppen (Multi-Admin)</h1>

<h2>3.1 Kontakte in 3 Sekunden per QR-Code verbinden</h2>
<p>
  Da Adlos keine zentralen Adressbücher speichert, verbindest du dich mit Menschen oder Diensten (wie Home Assistant oder Adlos Work)
  direkt per <strong>QR-Code</strong>:
</p>
<ol>
  <li><strong>Person A</strong> öffnet <strong>⚙️ Einstellungen → Mein QR-Code (Kontakt-Code)</strong> (Abb. 3). Es wird ein sicherer Einweg-Code erzeugt, der nach dem Scan automatisch entwertet wird.</li>
  <li><strong>Person B</strong> tippt auf dem Startbildschirm auf <strong>Kontakt hinzufügen</strong> und scannt den QR-Code.</li>
  <li>Beide Apps tauschen vollautomatisch per verschlüsseltem Handshake den gemeinsamen AES-256-Schlüssel aus. Der Chat ist sofort einsatzbereit.</li>
</ol>

{phone_pair("08_my_qr_code.png", "Abb. 3: Persönlicher Einweg-Kontakt-QR-Code zum sicheren Koppeln ohne Telefonnummer.", "10_create_group.png", "Abb. 4: Neue verschlüsselte Gruppe erstellen – wähle einfach bestehende Kontakte oder Bots (z. B. Adlos Work) aus.", "104mm")}

<h2>3.2 Verschlüsselte Gruppen &amp; Multi-Admin (seit v1.0.8)</h2>
<ul>
  <li><strong>📱 Telefonkontakte &amp; Telefonnummer-Suche (neu in v1.0.18):</strong> Tippe unten auf <strong>Kontakte</strong>, um Telefonkontakte mit Adlos-Konto direkt anhand des Badges <em>„Über Adlos chatten“</em> zu erkennen (ohne störende Pop-ups, 100 % Zero-Knowledge per lokalem SHA-256-Hash) oder direkt eine Telefonnummer einzugeben. Die eigene Nummer lässt sich optional in den Einstellungen hinterlegen.</li>
  <li><strong>🔗 QR koppeln:</strong> Der QR-Button verbindet weiterhin Web-App, Home Assistant, Adlos Work und QR-Kontakte per Einweg-Scan.</li>
  <li><strong>Gruppe erstellen:</strong> Tippe auf <strong>Gruppe</strong>, vergib einen Gruppennamen und hake alle gewünschten Mitglieder (inkl. optionaler Gruppen-Bots wie <em>Adlos Work</em>) an.</li>
  <li><strong>Multi-Admin-Verwaltung:</strong> In den Raumeinstellungen (⚙️ im Chat oben rechts) können Gruppen-Administratoren weitere Mitglieder zu Admins ernennen, neue Teilnehmer nachladen oder Mitglieder entfernen.</li>
  <li><strong>Saubere Gruppenauflösung:</strong> Wenn eine Gruppe durch einen Admin (oder automatisch durch Archivierung in Adlos Work) aufgelöst wird, entfernt Adlos den Raum sauber bei allen Mitgliedern, ohne dass veraltete Einladungen den Raum wiederbeleben.</li>
</ul>

<!-- ==================== KAPITEL 4 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">4</span>Chats, Medien, PDF-Scanner &amp; Aufgaben</h1>
<p>
  Im Chat tippst du links neben dem Eingabefeld auf die <strong>Büroklammer (📎)</strong>, um das Anhangsmenü zu öffnen.
  Rechts neben dem Textfeld nimmst du per Mikrofon-Symbol direkt verschlüsselte <strong>Sprachnachrichten</strong> auf
  (auch in Bot- und Home-Assistant-Räumen).
</p>

{phone_pair("04_attachment_menu.png", "Abb. 5: Chat-Ansicht mit geöffnetem Anhangsmenü (Foto, Video, Kamera, Cam-Video, Aufgabe, Standort, Datei/PDF-Scan).", "05_task_dialog.png", "Abb. 6: Interaktive Aufgaben-Karte mit Titel, Fälligkeitsdatum, Notizen und Zuweisung direkt im Chat.", "104mm")}

<h2>Alle Nachrichten- &amp; Medienformate</h2>
<table>
  <thead><tr><th style="width:28%;">Funktion</th><th>Bedienung &amp; Besonderheiten</th></tr></thead>
  <tbody>
    <tr><td><strong>📄 On-Device PDF-Scanner</strong></td><td>Scanne ein- oder mehrseitige Belege, Verträge oder Lieferscheine direkt mit der Kamera auf dem Gerät zu einem kompakten PDF und versende es verschlüsselt (ideal für Adlos Work &amp; Paperless-ngx).</td></tr>
    <tr><td><strong>📸 Fotos &amp; 🎥 Videos</strong></td><td>Direkt aus Galerie oder Kamera (Upload-Limit bis <strong>90 MB</strong>). Videos werden platzsparend mit Vorschau-Thumbnail komprimiert (erst <em>Medium</em>, ab &gt; 50 MB Fallback auf <em>Low</em>); in Adlos Web lassen sich Medien per echtem Browser-Download sichern.</td></tr>
    <tr><td><strong>🎙️ Sprachnachrichten</strong></td><td>Verschlüsselte Sprachaufnahmen inkl. Unterstützung für Autoplay &amp; dringende Durchsagen (z. B. aus Home Assistant).</td></tr>
    <tr><td><strong>✅ Aufgaben-Karten</strong></td><td>Erstelle teilbare Aufgaben mit Datum, Beschreibung und Zuweisung direkt im verschlüsselten Chat.</td></tr>
    <tr><td><strong>📍 Standort &amp; Share Sheet</strong></td><td>Teile deine aktuelle Position auf Basis von OpenStreetMap oder sende Dateien/Fotos aus anderen Android-Apps direkt über das <em>Teilen</em>-Menü an Adlos.</td></tr>
  </tbody>
</table>

<!-- ==================== KAPITEL 5 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">5</span>HD Sprach- &amp; Videoanrufe (WebRTC)</h1>
<p>
  Direkt oben rechts in jedem 1:1-Chat findest du das <strong>Telefon-Symbol (📞)</strong> für Sprachanrufe und das
  <strong>Kamera-Symbol (🎥)</strong> für Videoanrufe. Alle Anrufe laufen verschlüsselt Peer-to-Peer via <strong>WebRTC</strong>.
</p>

<div class="card-grid">
  <div class="mini-card">
    <h4>📱 Vollbild-Anrufe über Sperrbildschirm</h4>
    <p>Seit <strong>v1.0.9</strong> erscheinen eingehende Anrufe auf Android im gewohnten Vollbild-Design direkt über dem Sperrbildschirm – inklusive Klingelton und sofortiger Annahme/Ablehnung. Seit <strong>v1.0.22</strong> funktioniert die direkte Annahme aus der Benachrichtigung auch zuverlässig nach einem App-Kaltstart.</p>
  </div>
  <div class="mini-card">
    <h4>🎧 Mobilfunk- &amp; 5G-optimiertes Opus HD</h4>
    <p>Adlos nutzt ein optimiertes Opus-HD-Audioprofil (64 kbps mit In-Band FEC gegen Paketverlust), gebündeltes ICE-Signaling und automatische Glare-Auflösung für stabile Gespräche unterwegs.</p>
  </div>
</div>

<div class="callout">
  <strong>🛡️ Robustes Anruf-Signaling (neu in v1.0.22)</strong>
  Eingehende Anrufe beenden das Klingeln automatisch nach <strong>50 Sekunden</strong>, schließen den Anrufdialog selbstständig und protokollieren einen verpassten Anruf – so bleibt das Gerät auch bei verpasstem <code>call_hangup</code> nie im „Besetzt“-Zustand hängen. Veraltete Anrufsignale (&gt; 55 Sek.) werden automatisch verworfen, Signale chronologisch verarbeitet, ein zentraler Single-Dialog-Guard verhindert gestapelte Anrufdialoge und plattformübergreifende GZip-SDP-Komprimierung (inkl. Adlos Web-App) sorgt für zuverlässige Browser-zu-Android-Anrufe.
</div>

<h2>Eigener TURN-Server (für strikte Firewalls / 5G-Netze)</h2>
<p>
  Standardmäßig nutzt Adlos integrierte STUN/TURN-Parameter für zuverlässigen Verbindungsaufbau. Falls du in streng abgeschotteten
  Firmennetzen telefonierst oder 100 % eigene Infrastruktur bevorzugst, kannst du unter <strong>⚙️ Einstellungen → Eigener TURN-Server (optional)</strong>
  deinen eigenen Coturn-Server (URL, Benutzername, Passwort) hinterlegen.
</p>

<!-- ==================== KAPITEL 6 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">6</span>Sicherheit: Biometrie, Raum-PIN &amp; Notfall-PIN</h1>
<p>
  Neben der automatischen Ende-zu-Ende-Verschlüsselung bietet Adlos mehrstufige Schutzmechanismen direkt auf dem Gerät:
</p>

{phone_pair("07b_app_settings_security.png", "Abb. 7: Globale Sicherheitseinstellungen mit Biometrie-App-Sperre, Kopplungs-PIN und Gerätesynchronisation.", "19_pin_protection_dialog.png", "Abb. 8: PIN-Schutz für einzelne Chats inklusive geheimer Notfall-PIN (Duress-PIN).", "102mm")}

<h2>Die drei Schutzebenen im Überblick</h2>
<ol>
  <li><strong>App-Sperre (Biometrie):</strong> Unter <strong>⚙️ App Einstellungen</strong> aktivierst du Fingerabdruck oder Gesichtserkennung. Beim Öffnen oder Wechseln aus dem Hintergrund bleibt Adlos gesperrt, bis du dich entsperrst.</li>
  <li><strong>Individueller Raum-PIN-Schutz:</strong> Öffne einen beliebigen Chat → Zahnrad (⚙️) oben rechts → <strong>🔒 PIN-Schutz einrichten</strong> (Abb. 8 &amp; 11). Der Chat ist ab sofort nur noch mit deiner persönlichen PIN einsehbar.</li>
  <li><strong>Diskrete Notfall-PIN (Duress-PIN):</strong> Optional kannst du im selben Dialog eine geheime <strong>Notfall-PIN</strong> definieren. Wird diese eingegeben, zeigt die App unauffällig eine Fehlermeldung („Falsche PIN“), löscht aber im Hintergrund sofort und unwiderruflich alle Nachrichten und Schlüssel dieses Raumes vom Gerät.</li>
</ol>

<div class="callout warn">
  <strong>⚠️ Wichtig bei der Notfall-PIN</strong>
  Die Löschung durch die Duress-PIN erfolgt sofort und endgültig lokal auf dem Gerät. Da Adlos keine Cloud-Backups deiner Chats speichert, können gelöschte Räume nicht wiederhergestellt werden.
</div>

<!-- ==================== KAPITEL 7 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">7</span>Adlos Web &amp; Desktop (Split-View &amp; QR-Kopplung)</h1>
<p>
  Mit <strong>Adlos Web</strong> (<code>https://web.adlos.de</code> oder selbst gehostet via Docker) sowie den Desktop-Apps
  (Linux, Windows, macOS) chattest du komfortabel am großen Bildschirm. Ab einer Breite von <strong>768 px</strong> schaltet
  Adlos automatisch in das moderne <strong>Master-Detail-Split-View-Layout</strong> (Kontaktliste links, aktiver Chat rechts).
</p>

{single_shot("11_web_client_qr_pairing.png", "Abb. 9: Adlos Web Startseite mit einmaligem Kopplungs-QR-Code für die verschlüsselte Übertragung vom Smartphone.", "86mm", 820)}

<h2>Smartphone in 5 Sekunden mit Browser/Desktop koppeln</h2>
<ol>
  <li>Öffne <code>https://web.adlos.de</code> (oder die Desktop-App) – auf dem Bildschirm erscheint ein frischer QR-Code.</li>
  <li>Öffne auf dem Smartphone <strong>Adlos → ⚙️ Einstellungen → Web-Gerät verknüpfen (QR scannen)</strong>.</li>
  <li>Scanne den QR-Code und bestätige die Kopplung per <strong>1-Tap-Bestätigung</strong> (seit v1.0.7 mit automatischem ephemerem Sitzungsschlüssel).</li>
  <li>Dein Konto, deine Kontakte, Gruppen und aktuelle Verläufe (inkl. reservierter Foto-Quote für <em>„Notizen an mich“</em>) werden Ende-zu-Ende-verschlüsselt synchronisiert.</li>
</ol>

<div class="callout tip">
  <strong>🧹 Ephemere Web-/Desktop-Sitzung für maximale Sicherheit</strong>
  Aus Datenschutzgründen werden alle lokal zwischengespeicherten Daten und Schlüssel im Browser bzw. auf Desktop-Geräten beim Schließen
  des Fensters restlos verworfen. Auf geteilten oder fremden Computern bleiben keinerlei Chat-Spuren zurück.
</div>

<!-- ==================== KAPITEL 8 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">8</span>Adlos Work in der App (Baustelle &amp; Außendienst)</h1>
<p>
  Ist dein Betrieb mit <strong>Adlos Work</strong> verbunden, erkennt die Adlos App Projekt- und Baustellengruppen automatisch
  und bietet Mitarbeitern im Außendienst speziell optimierte Werkzeuge direkt im Chat:
</p>

<div class="card-grid">
  <div class="mini-card">
    <h4>⏱️ Stille Stempel-Leiste &amp; Sperrbildschirm-Stoppuhr</h4>
    <p>Oben im Auftrags-Chat erscheinen kompakte Buttons (<strong>Start</strong>, <strong>Pause</strong>, <strong>Weiter</strong>, <strong>Ende</strong>, <strong>Schließen</strong>). Neu in <strong>v1.0.15</strong>: Bei geplanten Terminen aus Adlos Work meldet sich die App genau zur gewählten Vorlaufzeit (<strong>Bei Termin</strong>, <strong>15 / 30 / 45 / 60 Min vorher</strong> – per Server-Push &amp; Offline-Alarm) direkt auf dem <strong>Sperrbildschirm</strong> mit <strong>▶ Start</strong> &amp; <strong>🗺️ Route</strong> sowie einer laufenden <strong>Sperrbildschirm-Stoppuhr</strong> (<strong>⏸ Pause</strong> / <strong>⏹ Ende</strong>) ohne die App öffnen zu müssen.</p>
  </div>
  <div class="mini-card">
    <h4>✓ 1-Klick „Schließen“ (v1.0.11)</h4>
    <p>Ist der Auftrag erledigt, tippt der Monteur neben <em>Start</em> einfach auf <strong>Schließen</strong>: Die laufende Schicht wird beendet, der Auftrag springt im Büro-Kanban auf <em>Abgeschlossen</em> (<code>/complete</code>) und der Raum wird lokal auf dem Smartphone aufgeräumt.</p>
  </div>
  <div class="mini-card">
    <h4>📸 Belege, PDF-Scan &amp; Sprachnotizen</h4>
    <p>Fotografierte Lieferscheine, mit dem On-Device PDF-Scanner erstellte Belege und gesprochene Baustellen-Notizen landen automatisch sortiert, KI-benannt und transkribiert in der Büro-Projektakte.</p>
  </div>
  <div class="mini-card">
    <h4>🔐 Passwortloser QR-Web-Login</h4>
    <p>Zum Einloggen im Adlos-Work-Web-Dashboard scannst du einfach den Login-QR-Code am PC mit der Adlos App – funktioniert sowohl nach 1:1-Kopplung als auch direkt über bestehende Projektgruppen.</p>
  </div>
  <div class="mini-card">
    <h4>💬 Allgemeiner Raum, dynamisches <code>/</code>-Befehlsmenü &amp; Live-Übersetzung</h4>
    <p>Connectoren (wie <strong>Adlos Work</strong>, Home Assistant oder eigene Bots) senden ihre verfügbaren <code>/</code>-Befehle dynamisch per E2EE-Protokoll (<code>type: "bot_commands"</code>) an die App. Sobald du <code>/</code> eintippst (oder den <code>/</code>-Button antippst), öffnet sich sofort das <strong>mehrsprachige Befehlsmenü</strong> in deiner App-Sprache (z. B. für <code>/urlaub</code>, <code>/krank</code>, <code>/arzt</code>, <code>/resturlaub</code>, <code>/ai</code> &amp; <code>/hilfe</code> in Adlos Work) – ganz ohne App-Update bei neuen Befehlen. Ist in Adlos Work die <strong>Live-Übersetzung</strong> aktiv, erscheinen Nachrichten aus dem Büro oder von anderssprachigen Kollegen automatisch in deiner App-Sprache – inklusive <em>„Original anzeigen“</em>-Umschalter.</p>
  </div>
</div>

<!-- ==================== KAPITEL 9 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">9</span>Self-Hosting, Server-Umzug &amp; Offene Schnittstelle</h1>

{phone_pair("07_app_settings.png", "Abb. 10: App-Einstellungen mit Sprache, eigenem PocketBase-Server und optionalem TURN-Server.", "06_room_settings.png", "Abb. 11: Raumeinstellungen mit Direktchat-ID, Server-Anzeige, Kontakt umbenennen, PIN-Schutz & Entfernen.", "100mm")}

<h2>9.1 Eigener PocketBase-Server &amp; nahtloser Umzug</h2>
<p>
  Möchtest du das Relay vollständig auf deinem eigenen VPS, Raspberry Pi oder Heimserver betreiben, starte einfach
  <a href="https://pocketbase.io">PocketBase</a>, lege die Base-Collection <code>messages</code> mit den 5 Feldern
  (<code>room</code>, <code>text</code>, <code>type</code>, <code>sender</code>, <code>file</code> – empfohlenes <code>maxSize</code>: <code>125829120</code> für 120 MB, inkl. Nginx <code>client_max_body_size 120M;</code>) an, schalte deren API Rules frei
  und trage die URL unter <strong>⚙️ Einstellungen → PocketBase Server</strong> ein (ausführliche Schritte in <code>POCKETBASE_SETUP.md</code>).
  Beim Speichern informiert Adlos deine bestehenden Kontakte vollautomatisch und verschlüsselt über deine neue Server-Adresse
  (<strong>Zero-Disruption Server-Migration</strong>).
</p>

<h2>9.2 Offene Schnittstelle &amp; das Adlos-Ökosystem</h2>
<p>
  Über das offene E2EE-Protokoll koppeln sich externe Systeme in 3 Sekunden per QR-Code – sie verhalten sich im Chat exakt wie normale Kontakte:
</p>
<table>
  <thead><tr><th style="width:26%;">Projekt / Integration</th><th>Funktion im Adlos Messenger</th></tr></thead>
  <tbody>
    <tr><td><strong>🏠 adloshacs</strong></td><td>Native Home-Assistant-Integration (HACS): Assist-Chat, Walkie-Talkie Sprachsteuerung, Kamera-Snapshots &amp; Alarm-TTS</td></tr>
    <tr><td><strong>🛠️ adlos-work</strong></td><td>Büro- &amp; Handwerker-Suite: Kanban, Kalender, CRM, DIN-5008-Rechnungen, Wartungsverträge, EU-Zeiterfassung &amp; Smart-Drop</td></tr>
    <tr><td><strong>🖥️ adlosmcp</strong></td><td>Verschlüsselte Fernsteuerung von PCs, Servern, Docker-Containern, VMs &amp; Live-Screenshots via KI/MCP</td></tr>
    <tr><td><strong>🤖 adlos-ai</strong></td><td>E2EE-Bridge zu lokalen LLMs (Ollama, LM Studio, vLLM) inkl. Foto-Vision &amp; Whisper-Sprachnotizen</td></tr>
    <tr><td><strong>⚡ adlos-automation</strong></td><td>n8n-Node &amp; CLI (<code>adlos-notify</code>) für 400+ Dienste, Server-Alerts, Uptime-Kuma &amp; Proxmox</td></tr>
    <tr><td><strong>🧩 Eigene Bots</strong></td><td>Entweder über PocketBase-Relay (<code>action: "adlos_contact"</code>) oder direkt per HTTP-Webhook (<code>action: "adlos_bot"</code>)</td></tr>
  </tbody>
</table>

<!-- ==================== KAPITEL 10 ==================== -->
<div class="page-break"></div>
<h1 class="ch"><span class="ch-num">10</span>Fehlerbehebung &amp; Häufige Fragen (FAQ)</h1>

<table>
  <thead><tr><th style="width:36%;">Frage / Symptom</th><th>Lösung</th></tr></thead>
  <tbody>
    <tr><td><strong>Keine Push-Benachrichtigungen im Hintergrund (Android)</strong></td><td>Prüfe in den Android-App-Einstellungen, ob Benachrichtigungen erlaubt sind und die Akku-Optimierung für Adlos auf <em>Uneingeschränkt</em> steht.</td></tr>
    <tr><td><strong>Zurück-Wischen nach Öffnen einer Benachrichtigung</strong></td><td>Seit <strong>v1.0.10</strong> führt die Zurück-Geste aus einem per Push geöffneten Chat direkt und zuverlässig auf den Adlos-Startbildschirm zurück.</td></tr>
    <tr><td><strong>Anrufe klingeln nicht über den Sperrbildschirm</strong></td><td>Erlaube in Android unter <em>App-Info → Benachrichtigungen</em> Vollbild-Benachrichtigungen für eingehende Anrufe (verfügbar ab v1.0.9).</td></tr>
    <tr><td><strong>Anruf direkt aus Benachrichtigung annehmen (Kaltstart)</strong></td><td>Seit <strong>v1.0.22</strong> initialisiert Adlos den Anruf beim Tippen auf <em>Annehmen</em> auch im Kaltstart sauber; abgelaufene Klingel-Benachrichtigungen (&gt; 55 Sek.) werden automatisch verworfen und als verpasster Anruf verbucht.</td></tr>
    <tr><td><strong>QR-Code wird nicht erkannt</strong></td><td>Stelle sicher, dass der Kamera-Zugriff für Adlos erteilt ist und das Display des Gegenübers ausreichend hell ist. Einweg-Codes nach Fehlschlag neu öffnen.</td></tr>
    <tr><td><strong>Nachrichten auf eigenem PocketBase-Server kommen nicht an</strong></td><td>Prüfe, ob die Collection <code>messages</code> exakt die 5 Felder enthält und alle 5 API Rules (List, View, Create, Update, Delete) entsperrt (leer) sind.</td></tr>
    <tr><td><strong>Videoanruf bricht im Mobilfunknetz ab</strong></td><td>Hinterlege unter <em>⚙️ Einstellungen → Eigener TURN-Server</em> einen erreichbaren TURN-Server (TLS/UDP) für strikte Carrier-Grade-NAT-Netze.</td></tr>
    <tr><td><strong>Web-Sitzung war nach Neustart weg</strong></td><td>Das ist beabsichtigtes Sicherheitsverhalten: Adlos Web &amp; Desktop arbeiten strikt ephemer und löschen Sitzungsdaten beim Schließen automatisch.</td></tr>
  </tbody>
</table>

<div class="callout">
  <strong>📌 Hinweis zur Aktualität dieser Anleitung</strong>
  Dieses Handbuch wird parallel zu jeder Weiterentwicklung des <strong>Adlos Messengers</strong> aktualisiert und erweitert.
  Die aktuellste Fassung liegt immer im GitHub-Repository unter <code>docs/Adlos_Anleitung.pdf</code>.
</div>

</body>
</html>
"""


def main():
    OUT_HTML.write_text(HTML, encoding="utf-8")
    try:
        cmd = [
            CHROME_BIN,
            "--headless=new",
            "--disable-gpu",
            "--no-sandbox",
            "--no-pdf-header-footer",
            f"--print-to-pdf={OUT_PDF}",
            OUT_HTML.as_uri(),
        ]
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=60)
        if res.returncode != 0 or not OUT_PDF.exists():
            raise RuntimeError(f"PDF build failed: {res.stderr}")
        print(f"✅ Built {OUT_PDF} ({OUT_PDF.stat().st_size // 1024} KB)")
    finally:
        if OUT_HTML.exists():
            OUT_HTML.unlink()


if __name__ == "__main__":
    main()
