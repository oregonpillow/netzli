# App Store

What goes into App Store Connect for Netzli 1.0, in English (07 › P5.5, 02 › *Release*), German, French and Italian
(P9.4). The owner wrote the promotional text and the description (2026-12-10), approved the other English texts
(2026-12-04), and enters them.

Each text is in a code block, ready to copy. Apple's limits are in brackets: in characters, except for the keywords,
which App Store Connect counts in bytes (UTF-8), so that é or ä counts twice and a list that's too long won't save
(2026-12-10).

## App information

- **Name** [30]: `Netzli`
- **Category**: Utilities. No secondary category.
- **Age rating**: 4+. In the questionnaire, *No* or *None* everywhere:
    - *Parental controls*: No. Apple means controls over what the app itself shows. Netzli's internet blocking controls
    the router, not the app's content.
    - *Unrestricted web access*: No. Links open in Safari, not in the app.
- **Privacy**: *Data Not Collected* (02 › *Security and privacy*).
- **Privacy policy URL**: https://oregonpillow.github.io/netzli/privacy/
- **Support URL**: https://oregonpillow.github.io/netzli/support/
- **Marketing URL** (optional): https://oregonpillow.github.io/netzli/
- **Copyright**: `2026 Timothy Pillow`
- **Price**: free. No in-app purchases.

## Texts

### Subtitle [30]

Says which routers Netzli is for, the first thing people need to know.

```text
For your Swisscom Internet-Box
```

### Promotional text [170]

It can change without a new version.

```text
Complete control over your Swisscom or Wingo Internet-Box! An open-source app to set up and monitor your router!
```

### Keywords [100]

Comma-separated, without spaces. App Store search already uses the name and the subtitle, so their words aren't
repeated; *internetbox* catches the name written without its hyphen.

```text
router,wifi,wlan,network,home,devices,guest,parental,speed test,vpn,wireguard,internetbox,fibre
```

### Description [4000]

```text
Netzli looks after your Swisscom Internet-Box from your iPhone. See what's on your home network, what the internet is doing right now and change the everyday settings without the router's web page.

IS EVERYTHING OK?
Home answers that on one screen: whether the internet works, how fast it is right now, how many devices are connected, and anything that needs you, e.g. a device that's blocked now or a router that restarted.

LIVE
Your router's traffic, with the last 15 minutes already graphed when Netzli opens. Split by wired devices, Wi-Fi band, guest Wi-Fi and wireless devices.

DEVICES
Who's connected and how much traffic they've used. Rename, block internet, give devices a bedtime schedule or a daily time limit, set static IPs, or wake them up.

WI-FI
Turn the Wi-Fi and guest Wi-Fi on/off, change Wi-Fi network names and passwords, share Wi-Fi as a QR code, schedule Wi-Fi hours.

AND MORE
Run speed tests, configure the router's own VPN with a QR code, perform router backups/restores/restarts, configure the router's lights. Advanced mode also adds firewall levels, port forwarding and DNS server configuration.

SAFE
Risky changes ask you for confirmation first. After every change, Netzli reads the setting back from the router.

PRIVATE
Netzli talks only to your router: on your home network, or through the router's VPN if configured. No account, no servers, no tracking, and nothing is collected! Passwords stay hidden until Face ID or the passcode shows them.

No router at hand? Try the in-app demo mode!


DISCLAIMER: THIS APP IS NOT AFFILIATED WITH OR ENDORSED BY SWISSCOM OR WINGO.
```

### What's new

Not needed for 1.0. 1.1's comes with its release, with Shortcuts and alerts, in all four languages; the App Review notes then add how to try them: the actions in the Shortcuts app, and More › Settings › Alerts, which in the demo works but sends nothing.

## German, French and Italian

**[owner]** In App Store Connect, add *German*, *French* and *Italian* to the version's languages (the menu at the top
right of its page), each with the texts below and its screenshots (*Screenshots*). Each language asks again for the
Support URL, and under *App Information* for the name (*Netzli*) and the Privacy Policy URL: the same as in English.
App Store Connect saves all languages at once, so a mistake in one, e.g. an empty Support URL, stops *Save* on every
page; the field is marked in its language. The age rating stays, and App Review reads the English notes. App Store
Connect's German is Germany's: the texts
are in Swiss spelling anyway, as the app is (01 › *Accessibility and languages*). They use the app's words, e.g. the
Home tab is *Übersicht*, *Accueil* and *Home* (08, 2026-12-09).

### German

Subtitle [30]:

```text
Für die Swisscom Internet-Box
```

Promotional text [170]:

```text
Volle Kontrolle über deine Internet-Box von Swisscom oder Wingo! Eine Open-Source-App, mit der du deinen Router einrichtest und überwachst!
```

Keywords [100]:

```text
router,wlan,wifi,heimnetz,geräte,gast,kindersicherung,speedtest,vpn,wireguard,internetbox,glasfaser
```

Description [4000]:

```text
Netzli kümmert sich vom iPhone aus um deine Swisscom Internet-Box. Sieh, was in deinem Heimnetz ist und was das Internet gerade macht, und ändere die alltäglichen Einstellungen ohne die Webseite des Routers.

IST ALLES IN ORDNUNG?
Die Übersicht beantwortet das auf einem Bildschirm: ob das Internet funktioniert, wie schnell es gerade ist, wie viele Geräte verbunden sind und alles, was dich braucht, z. B. ein Gerät, das gerade gesperrt ist, oder ein Router, der neu gestartet hat.

LIVE
Der Datenverkehr deines Routers, mit den letzten 15 Minuten schon in der Grafik, wenn Netzli öffnet. Aufgeteilt nach Geräten am Kabel, WLAN-Band, Gast-WLAN und WLAN-Geräten.

GERÄTE
Wer verbunden ist und wie viel Datenverkehr die Geräte gebraucht haben. Benenne Geräte um, sperre ihr Internet, gib ihnen einen Zeitplan für die Nacht oder ein tägliches Zeitlimit, feste IP-Adressen, oder wecke sie auf.

WLAN
Schalte das WLAN und das Gast-WLAN ein und aus, ändere die Namen und Passwörter der WLANs, teile das WLAN als QR-Code und leg einen WLAN-Zeitplan fest.

UND MEHR
Mach Speedtests, richte das VPN des Routers mit einem QR-Code ein, mach Backups des Routers, stell sie wieder her, starte ihn neu und stell seine Leuchten ein. Der erweiterte Modus bringt zudem Firewall-Stufen, Portweiterleitung und DNS-Server-Einstellungen dazu.

SICHER
Bei riskanten Änderungen fragt Netzli zuerst nach. Nach jeder Änderung liest Netzli die Einstellung vom Router zurück.

PRIVAT
Netzli spricht nur mit deinem Router: im Heimnetz oder, falls eingerichtet, über das VPN des Routers. Kein Konto, keine Server, kein Tracking, und es wird nichts gesammelt! Passwörter bleiben verborgen, bis Face ID oder dein Code sie anzeigt.

Kein Router zur Hand? Probier den Demomodus in der App aus!


HINWEIS: DIESE APP STEHT IN KEINER VERBINDUNG ZU SWISSCOM ODER WINGO UND WIRD VON IHNEN NICHT UNTERSTÜTZT.
```

### French

Subtitle [30]:

```text
Pour l’Internet-Box Swisscom
```

Promotional text [170]:

```text
Le contrôle complet de votre Internet-Box Swisscom ou Wingo! Une app open source pour configurer et surveiller votre routeur!
```

Keywords [100]:

```text
routeur,wifi,réseau,appareils,invité,contrôle parental,test de vitesse,vpn,internetbox,fibre
```

Description [4000]:

```text
Netzli s’occupe de votre Internet-Box Swisscom depuis votre iPhone. Voyez ce qui est connecté à votre réseau domestique et ce que fait Internet en ce moment, et modifiez les réglages courants sans passer par la page web du routeur.

TOUT VA BIEN?
L’Accueil vous répond sur un seul écran: si Internet fonctionne, sa vitesse en ce moment, le nombre d’appareils connectés et tout ce qui demande votre attention, p. ex. un appareil bloqué en ce moment ou un routeur qui a redémarré.

LIVE
Le trafic de votre routeur, avec les 15 dernières minutes déjà en graphique à l’ouverture de Netzli. Réparti par appareils filaires, bande Wi-Fi, Wi-Fi invité et appareils sans fil.

APPAREILS
Qui est connecté et combien de trafic chacun a utilisé. Renommez les appareils, bloquez leur accès à Internet, donnez-leur une programmation pour la nuit ou une limite de temps quotidienne, des adresses IP fixes, ou réveillez-les.

WI-FI
Activez et désactivez le Wi-Fi et le Wi-Fi invité, changez les noms et les mots de passe des réseaux Wi-Fi, partagez le Wi-Fi avec un code QR et définissez une programmation du Wi-Fi.

ET PLUS ENCORE
Lancez des tests de vitesse, configurez le VPN du routeur avec un code QR, sauvegardez, restaurez et redémarrez le routeur, et réglez ses voyants. Le mode avancé ajoute aussi les niveaux du pare-feu, la redirection de port et la configuration des serveurs DNS.

SÛR
Avant un changement risqué, Netzli vous demande confirmation. Après chaque changement, Netzli relit le réglage sur le routeur.

PRIVÉ
Netzli ne communique qu’avec votre routeur: sur votre réseau domestique, ou via le VPN du routeur s’il est configuré. Pas de compte, pas de serveurs, pas de suivi, et aucune donnée collectée! Les mots de passe restent masqués jusqu’à ce que Face ID ou votre code les affiche.

Pas de routeur sous la main? Essayez le mode démo de l’app!


AVERTISSEMENT: CETTE APP N’EST PAS AFFILIÉE À SWISSCOM NI À WINGO, ET N’EST PAS APPROUVÉE PAR CES ENTREPRISES.
```

### Italian

Subtitle [30]:

```text
Per l’Internet-Box Swisscom
```

Promotional text [170]:

```text
Il controllo completo della tua Internet-Box Swisscom o Wingo! Un’app open source per configurare e monitorare il tuo router!
```

Keywords [100]:

```text
router,wifi,rete,dispositivi,ospiti,controllo parentale,speed test,vpn,wireguard,internetbox,fibra
```

Description [4000]:

```text
Netzli si occupa della tua Internet-Box Swisscom dal tuo iPhone. Vedi cosa c’è sulla tua rete domestica e cosa sta facendo internet in questo momento, e modifica le impostazioni di tutti i giorni senza passare dalla pagina web del router.

VA TUTTO BENE?
La Home te lo dice in una sola schermata: se internet funziona, quanto è veloce in questo momento, quanti dispositivi sono connessi e tutto ciò che richiede la tua attenzione, ad es. un dispositivo bloccato in questo momento o un router che si è riavviato.

LIVE
Il traffico del tuo router, con gli ultimi 15 minuti già nel grafico all’apertura di Netzli. Suddiviso per dispositivi via cavo, banda Wi-Fi, Wi-Fi ospiti e dispositivi wireless.

DISPOSITIVI
Chi è connesso e quanto traffico ha usato. Rinomina i dispositivi, blocca il loro accesso a internet, dai loro una programmazione per la notte o un limite di tempo giornaliero, indirizzi IP fissi, o riattivali.

WI-FI
Accendi e spegni il Wi-Fi e il Wi-Fi ospiti, cambia i nomi e le password delle reti Wi-Fi, condividi il Wi-Fi con un codice QR e imposta una programmazione del Wi-Fi.

E ALTRO ANCORA
Esegui speed test, configura la VPN del router con un codice QR, fai backup, ripristini e riavvii del router e regola le sue spie. La modalità avanzata aggiunge anche i livelli del firewall, l’inoltro porte e la configurazione dei server DNS.

SICURO
Prima di una modifica rischiosa, Netzli ti chiede conferma. Dopo ogni modifica, Netzli rilegge l’impostazione dal router.

PRIVATO
Netzli comunica solo con il tuo router: sulla tua rete domestica o tramite la VPN del router, se configurata. Nessun account, nessun server, nessun tracciamento e nessun dato raccolto! Le password restano nascoste finché Face ID o il codice non le mostrano.

Nessun router a portata di mano? Prova la modalità demo nell’app!


AVVISO: QUESTA APP NON È AFFILIATA A SWISSCOM O A WINGO, NÉ APPROVATA DA LORO.
```

## App Review

- **Sign-in required**: No. Netzli has no account; the router's password is the household's own.
- **Notes** [4000]:

```text
Netzli manages a home router, the Swisscom Internet-Box, on the local network. It has no account and no server.

Without the router, tap "Try the demo" on the first screen: every feature works, with a made-up household and simulated traffic. A banner at the top says it's the demo; "Leave demo" there goes back to the first screen.

To see the advanced settings too (firewall, port forwarding, DNS servers, backups), turn on More > Settings > Advanced mode.

Showing a Wi-Fi password, a VPN configuration or a backup asks for Face ID or the passcode. Photos is used only to save the Wi-Fi's QR code, from the share sheet's "Save Image".

About VPN: Netzli has no VPN features. It doesn't create or connect to a VPN on the iPhone (no Network Extension, no VPN entitlement or configuration) and never sees the iPhone's traffic. The router has a WireGuard VPN server built in, and More > Remote access is its settings screen, as on the router's own web page: it turns that server on or off, and adds or removes the devices that may connect. For a new device, the router makes a WireGuard configuration, which Netzli shows as a QR code or a .conf file for the official WireGuard app to import; the WireGuard app makes the connection. Netzli collects no user information, through this or otherwise, has no server and shares nothing with third parties: it talks only to the user's own router. The configurations of devices added from this iPhone stay in its Keychain, to be shown again. In the demo: More > Remote access.
```

- **Contact**: the owner's name, e-mail and phone, which only Apple sees.

## TestFlight

For P5.7 (07), which the owner decided against on 2026-12-30 (08): a few households test a build before the release, ideally one with a DSL line (Internet-Box 3 or 5),
one with an Internet-Box 5, and one with WLAN-Boxes (08 › H12 to H15). They're *external* testers: Apple reviews the
first build for TestFlight (*Beta App Review*, usually within a day), and the later ones of the same version mostly
not.

`tools/testflight.sh` uploads a build of `main`, version 1.0.0 with the number of commits on `main` as its build
number (02 › *Release*). The agent runs it after each merge that testers should get (08, 2026-12-04). **[owner]** In
App Store Connect › Netzli › TestFlight:

- **Test Information**: the texts below; the feedback e-mail is the owner's. *Privacy Policy URL* stays empty until
  the pages are online (P5.8): it isn't required for TestFlight.
- **Beta App Review Information**: the contact, and the App Review notes above.
- **External Testing**: a group, *Households*, with the build. Testers join by e-mail invitation or a public link;
  each needs an iPhone with iOS 18 or later and the TestFlight app.

### Beta App Description [4000]

```text
Netzli shows and manages your Swisscom Internet-Box from your iPhone: what's connected, your Wi-Fi and guest Wi-Fi, how fast the internet is right now, when your children's devices are online, and more.

This test is for households with an Internet-Box. Netzli was built with an Internet-Box 4 on a fibre line: does it work just as well with yours?

Without a router, tap "Try the demo" on the first screen.
```

### What to Test [4000]

```text
Thank you for testing Netzli!

1. At home, on your Wi-Fi, open Netzli and log in with the password of your router's web page (internetbox.swisscom.ch).
2. Look around: Home, Live, Devices, Wi-Fi and More. Is anything missing, wrong or hard to understand?
3. Try something you can easily undo, such as the guest Wi-Fi on and off, or a new name for a device.

Especially helpful: an Internet-Box 3 or 5, a DSL (copper) line, or WLAN-Boxes. Please send screenshots of Home, Live, and More > Router, which shows your model.

To send feedback, take a screenshot in Netzli and tap "Share Beta Feedback", or open the TestFlight app > Netzli > "Send Beta Feedback". Screenshots show your devices' names: crop them out if you prefer.

Netzli talks only to your router, and sends nothing anywhere else. TestFlight sends crash reports to the developer.
```

### Feedback

TestFlight's feedback, with its screenshots, is in App Store Connect › TestFlight › *Feedback*, and crashes under
*Crashes*. It shows testers' devices and networks: it stays there, and only what was learned about their routers goes
into the docs (08), as for the owner's router, without names or addresses. The build number gives the commit.

## Screenshots

`tools/app-store-screenshots.sh` makes them with the UI test `AppStoreScreenshots`: the demo without its banner
(`-screenshots`), at 9:41 with a full battery, in light mode, in each language. German, French and Italian have Swiss
formats, and the demo's device names in that language, e.g. "Lenas iPad" (08, 2026-12-09). They're saved in
`build/app-store/<simulator>/<language>/`, e.g. `build/app-store/iPhone 18 Pro/de/`, which git ignores: each
language's set goes to its language in App Store Connect.

| Order | Screen |
| --- | --- |
| 1 | Home |
| 2 | Live |
| 3 | Devices |
| 4 | A device: Noah's iPad, watching videos |
| 5 | The schedule editor: Lena's iPad, every night |
| 6 | Share Wi-Fi, with the QR code |
| 7 | Speed test, with its result |

The iPad has 6: Live shows the 5 GHz band's devices next to the breakdown, and Devices shows Noah's iPad next to the
list, in place of 3 and 4.

The script makes the sizes App Store Connect asks for, about 3 minutes per size and language:

- **6.3-inch iPhone** ("iPhone with Dynamic Island, medium display"), the one size App Store Connect requires: the
  iPhone 18 Pro simulator, 1206 × 2622 pixels. App Store Connect scales them for the other iPhones. The 6.9-inch size
  (1320 × 2868) is optional: App Store Connect didn't take those for the required size (08, 2026-12-06).
- **iPhone Duo**, its outer display: 1398 × 2034 pixels. App Store Connect requires them from April 2027 for apps
  built with the iOS 27.1 SDK or later, as Netzli is, and the store then shows a "made for iPhone Duo" badge. Netzli
  runs on it as on any iPhone, without a layout of its own (P8). **[owner]** try it on the Duo simulator before the
  release.
- **13-inch iPad**, from 1.1, which runs on the iPad (P8.1): the iPad Pro 13-inch (M5) simulator, 2064 × 2752 pixels.
  App Store Connect scales them for the other iPads. The script installs the app anew first, as the iPad keeps an
  app's windows, and a window left from before shows as "1 Hidden Window".
