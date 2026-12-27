# pc-tweak

Ein Befehl, sichere Windows-Tweaks für mehr FPS und weniger Latenz. Für Windows 10 (ab 2004) und Windows 11.

## Benutzen

1. Rechtsklick auf den Start-Knopf, dann **Terminal (Administrator)** anklicken. Bei Windows 10 heißt es **Windows PowerShell (Administrator)**.
2. Bei der Windows-Frage auf **Ja** klicken.
3. Das hier mit `Strg + V` einfügen und Enter drücken:

```
irm https://raw.githubusercontent.com/tjarkpanzenhagen-gif/pc-tweak/main/tweak.ps1 | iex
```

4. Falls Fortnite installiert ist: `J` stellt es auf maximale FPS, mit schlichterer Grafik. Nur Enter lässt die Grafik, wie sie ist.
5. Am Ende Enter für den Neustart drücken. Nur wenn sich die Hz geändert haben, fragt das Script vorher, ob alle Monitore ein Bild zeigen.

**Rückgängig machen:** gleichen Befehl nochmal starten, dann `Z` und Enter.

Der Weg über `Windows + R` klappt unter Windows 11 oft nicht. Windows sperrt ihn, weil Betrüger ihre Opfer genau so zum Start von Schadsoftware bringen.

## Was passiert

Vor jeder Änderung wird der alte Wert gesichert. Was schon gut eingestellt ist, bleibt unberührt.

| Tweak | Wirkung |
| --- | --- |
| Monitor auf maximale Hz | Viele 144-Hz-Monitore laufen unbemerkt mit 60 Hz. Größter spürbarer Gewinn. Ohne Bestätigung gelten nach dem Neustart wieder die alten Hz. |
| Energiemodus „Beste Leistung“ | CPU taktet schneller hoch. [Von Microsoft empfohlen](https://support.microsoft.com/en-us/windows/tips-to-improve-pc-performance-in-windows-b3b3ef5b-5953-fb6a-2528-4bbed82fba96). Ryzen 9 X3D bleibt auf „Ausbalanciert“, weil sonst das Parken der langsameren Kerne ausfallen kann. |
| Optimierung für Fenster-Spiele | [Weniger Latenz](https://support.microsoft.com/en-us/article/3f006843-2c7e-4ed0-9a5e-f9389e535952) bei DirectX 10 und 11 im Fenster- und Randlos-Modus. |
| Hintergrundaufnahme aus | [Kostet laut Xbox-Team Leistung](https://news.xbox.com/en-us/2016/10/14/tips-on-windows-10-and-game-dvr-optimization). Manuelle Aufnahmen gehen weiter. |
| Alle Spiele auf der schnellen Grafikkarte | Nur bei PCs und Laptops mit zwei Grafikkarten. Gilt für jedes Spiel, das Windows schon einmal erkannt hat. |
| VSync aus in Spielen | [VSync erhöht die Eingabe-Latenz](https://www.blurbusters.com/gsync/gsync101-input-lag/). Gilt für Fortnite, Valorant, PUBG, Marvel Rivals und viele andere Unreal-Engine-Spiele, dazu CS2, Apex, Overwatch, Rainbow Six Siege, Battlefield 6, Rocket League und Minecraft. Ohne G-Sync oder FreeSync kann das Bild dafür bei schnellen Bewegungen sichtbar reißen. |
| Reflex, Anti-Lag 2 und XeLL an | Falls es aus war, passend zur Grafikkarte: NVIDIA Reflex in Fortnite, Overwatch, Rainbow Six Siege und Battlefield 6, AMD Anti-Lag 2 und Intel XeLL in Battlefield 6. |
| NVIDIA-Treiber: Modus mit geringer Latenz „Ein“ | [Höchstens ein Bild wartet in der Schlange](https://www.nvidia.com/en-gb/geforce/news/gamescom-2019-game-ready-driver) statt bis zu drei. Wirkt in DirectX-9- und DirectX-11-Spielen, wenn die Grafikkarte bremst. „Ultra“ bleibt unberührt. |
| AMD-Treiber: Radeon Anti-Lag an | [Rund 2 bis 10 ms weniger Latenz](https://www.techspot.com/article/1879-amd-radeon-anti-lag/), wenn die Grafikkarte bremst. Schaltet nie Anti-Lag+ ein und lässt Karten mit Radeon Chill in Ruhe. |
| FPS-Grenzen weg | Nur bei Monitoren über 60 Hz: Fortnite von 60 auf Monitor-Hz, [Roblox von 60](https://devforum.roblox.com/t/introducing-the-maximum-framerate-setting/2995965) auf bis zu 240, Minecraft von 120 auf unbegrenzt. |
| Fortnite auf maximale FPS | Nur nach einem `J`: Leistungsmodus, einfache Modelle, Reflex „Ein + Boost“. Ohne `J` ändert sich an der Grafik nur die Bewegungsunschärfe. |
| Mausbeschleunigung aus | Gleiche Handbewegung, gleicher Weg. Ändert das Mausgefühl, in Spielen mit eigener Mausabfrage ändert sich nichts. |
| Einrast-Tasten-Fenster aus | Fünfmal Umschalt drücken öffnet mitten im Spiel kein Windows-Fenster mehr. Wer die Funktion benutzt, behält sie. |
| Launcher und Updater aus dem Autostart | Mehr freie CPU und RAM. Betrifft z. B. Steam, Epic, EA, Spotify und Copilot. Alles bleibt installiert und startet normal per Klick. Messenger wie Discord und Teams bleiben im Autostart. |
| Spielemodus an | Nur falls er abgeschaltet war. |
| GPU-Planung per Hardware | Nur RTX 40 und 50. Voraussetzung für DLSS Frame Generation. |
| Update-Upload an andere PCs aus | Upload bleibt frei fürs Spiel. |
| Transparenz aus | Nur bei höchstens 8 GB RAM. |
| Reparaturen | Macht schlechte Tweaks anderer Tools rückgängig: erzwungener HPET-Timer, fehlende Auslagerungsdatei, abgeschaltetes TRIM. |

Zum Schluss nennt das Script Bremsen, die nur von Hand lösbar sind, falls sie auf dem PC vorkommen:

- Monitor steckt am Mainboard statt an der Grafikkarte
- XMP/EXPO aus: RAM läuft langsamer, als er laut Typnummer kann, [Messungen bei TechSpot](https://www.techspot.com/review/2866-ddr5-ram-stock-vs-xmp-expo/)
- Windows 11 zu alt für den [Ryzen-Patch KB5041587](https://www.computerbase.de/2024-08/mehr-fps-in-spielen-ryzen-optimierungen-per-patch-auch-fuer-windows-11-23h2/)
- Resizable BAR aus: bringt je nach Spiel wenig bis viel, [Messungen bei TechPowerUp](https://techpowerup.com/review/nvidia-pci-express-resizable-bar-performance-test/27.html). Eine [Intel Arc A770 verliert ohne 20 bis 24 %](https://www.tomshardware.com/news/arc-a770-loses-25-percent-performance-without-resizable-bar).
- Programme, die im Hintergrund gerade CPU fressen, mit Name und Prozent
- Grafikkarte im falschen Steckplatz, Laptop ohne direkten Grafikmodus (MUX), fehlender AMD-Chipsatztreiber beim Ryzen 9 X3D
- NVIDIA Reflex, AMD Anti-Lag 2 oder Intel XeLL in den Spielen nutzen, Discord-Overlay aus
- alter oder fehlender Grafiktreiber, nur ein RAM-Riegel, volles Laufwerk, Festplatte statt SSD, WLAN statt LAN

## Was absichtlich fehlt

| Nicht enthalten | Grund |
| --- | --- |
| Speicherintegrität (VBS/HVCI) abschalten | Bringt [je nach PC etwas FPS](https://www.tomshardware.com/news/windows-11-gaming-benchmarks-performance-vbs-hvci-security/2), schwächt aber den Schutz. [Vanguard](https://support.riotgames.com/en-us/riot/support-tools/enable-memory-integrity) und [FACEIT](https://support.faceit.com/hc/en-us/articles/8546882512284-Enabling-Memory-Integrity-HVCI) können sie verlangen. |
| Grafiktreiber automatisch installieren | Neue Treiber sind nicht immer besser. Das Script meldet nur alte Treiber. |
| Defender, Updates oder Dienste abschalten, „Debloat“ | Kein belegter FPS-Gewinn gefunden, dafür echte Risiken. |
| Hardwarebeschleunigung in Discord, Steam oder Spotify umschalten | Kann helfen oder schaden. In einem [Test mit Discord](https://www.technewstoday.com/discord-hardware-acceleration/) liefen die meisten Spiele ohne schneller, CS:GO und Valorant etwas langsamer. Lohnt sich nur bei Rucklern. |
| Fortnite „Gestreamte Inhalte vorab herunterladen“ | [Epic hat die Option entfernt](https://www.epicgames.com/help/fortnite-battle-royale-c-202300000001636/technical-support-c-202300000001719/fortnite-a202300000080378). |
| NVIDIA „Maximale Leistung bevorzugen“ | Kostet dauerhaft Strom und Lüfterlärm. Kein unabhängiger Test mit klarem Gewinn gefunden. |
| Intel „Low Latency Mode“ im Treiber | Ein Nutzer meldet [CS2 mit 30 statt 120 FPS](https://community.intel.com/t5/Intel-Arc-Discrete-Graphics/huge-fps-drop-when-enable-LL/m-p/1735473), Intel untersucht es. |
| AMD Anti-Lag+ | Hat in CS2 [zu Sperren geführt](https://www.pcgamer.com/amd-yeets-its-latest-gpu-driver-in-response-to-anti-lag-causing-bans-in-counter-strike-2). |
| MSI-Modus für die Grafikkarte erzwingen | Keine Messung mit spürbarem Gewinn gefunden. Geht es schief, bleibt der Bildschirm schwarz. |
| VSync in GTA V, LoL und Call of Duty | Selbst im Spiel ausschalten. GTA V kann mit sehr hohen FPS ruckeln, bei den anderen ist das Dateiformat nicht verlässlich genug. |
| `SystemResponsiveness=0` | Mythos. [Windows macht aus Werten unter 10 wieder 20](https://learn.microsoft.com/en-us/windows/win32/procthread/multimedia-class-scheduler-service). |
| `NetworkThrottlingIndex`, `Win32PrioritySeparation`, Nagle | Keine belastbaren Messungen gefunden. |

## Entwicklung

`tweak.ps1` auf `main` läuft sofort auf jedem PC, der den Befehl startet. Änderungen deshalb erst auf einem Branch testen und nur bei grünen Tests nach `main` übernehmen.

- **`test`** (rund 1 Minute): verstellt Windows Server 2022, Server 2025 und Windows 11 ARM absichtlich, startet das Script und prüft Tweaks, zweiten Lauf und Zurücksetzen. Enthält einen virtuellen 240-Hz-Monitor, nachgebaute Einstellungsdateien der Spiele, einen Ersatz für die Treiber-Bibliotheken von NVIDIA und AMD (gebaut mit den offiziellen Headern von [NVIDIA](https://github.com/NVIDIA/nvapi) und [AMD](https://github.com/GPUOpen-LibrariesAndSDKs/ADLX)) und simulierte PCs (Ryzen 9 X3D mit RTX 5090, Laptop mit RTX 4070, Intel Arc B580, Radeon RX 9070 XT).
- **`real-pc`** (nur bei Pull Requests, dauert länger): installiert Windows 11 und Windows 10 (x64) in einer VM und bedient das Script wie ein Mensch: Fenster öffnen, einfügen, Admin-Rechte, Neustart. Danach prüft es, ob alles den Neustart überlebt hat, und setzt alles zurück.
