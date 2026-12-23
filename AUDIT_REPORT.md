# Audit-Bericht GuevenTube (iOS + tvOS)

**Stand:** Branch `audit/full-ios27-tvos27-verification`, Workflow `.github/workflows/apple-full-audit-v27.yml`.
Alle Zahlen stammen aus echten GitHub-Actions-Läufen. Nicht Gemessenes ist ausdrücklich als „nicht erhoben" markiert.

## 0. Kernaussage

**iOS 27 und tvOS 27 sind NICHT verifiziert (`CI-BLOCKER`).** Alle Läufe fanden auf iOS/tvOS 26.5 statt.

## 1. GitHub-Actions-Nachweis

| Punkt | Wert |
|---|---|
| Runner | `macos-26` |
| Xcode | 26.6 (Build 17F113), Log Job 152722233775 |
| Simulator-Runtimes (Gate-Log) | iOS 26.2 / 26.4 / 26.5, tvOS 26.2 / 26.4 / 26.5, **keine 27.x** |
| Genutzte Runtime | iOS 26.5, tvOS 26.5 |
| Referenz-Lauf (alle Jobs grün) | 49600629085, Commit `667fa0c` |
| Lauf mit tvOS-Fokus-Tests (6/6 grün) | 49594942867, Job 152722233134 |
| Lauf mit vollständiger Test-Anzahl iOS | 49592352900, Job 152712922627 |

**CI-BLOCKER:** Das Gate (`gate`-Schritt je Plattform) schreibt `xcodebuild -version`, `-showsdks`, `simctl list runtimes` und `devices` in den Job-Log und ins Step-Summary. Benötigt wird ein Runner-Image mit Xcode 27 und iOS-27-/tvOS-27-Simulator-Runtime. Ein solches Image kenne ich nicht [geraten]. Sobald eines vorhanden ist, genügt `runs-on` zu ändern; das Gate stellt dann `ok=true`.

### Statistik je Plattform (Lauf 49600629085 bzw. 49592352900)

| Plattform | Passed | Failed | Skipped | Coverage | Warnungen |
|---|---|---|---|---|---|
| GuevenCore (swift test, ohne Abdeckung) | 479 | 0 | nicht erhoben | nicht erhoben¹ | nicht erhoben |
| iOS 26.5 App-Unit-Tests | 33 | 0 | nicht erhoben | nicht erhoben | nicht erhoben |
| tvOS 26.5 Unit-Tests | 9 | 0 | nicht erhoben | nicht erhoben | nicht erhoben |
| tvOS 26.5 UI (nur `AuditFocusTests`) | 6 | 0 | nicht erhoben | – | – |
| iOS UI | **nicht ausgeführt** (siehe F4) | – | – | – | – |

¹ Der Abdeckungslauf von GuevenCore stürzt auf macos-26 ab (F1). Die `.xcresult`-Bundles mit Abdeckung liegen als Artefakte `audit-iOS` und `audit-tvOS`; ich habe sie nicht ausgewertet. Die Core-Abdeckung (Gate 93 %) wird in `ios.yml` (`coverage-core`, macos-15) gemessen und wurde hier nicht erneut geprüft.

## 2. Funktions-Abdeckungsmatrix (neu geschriebene Audit-Tests + vorhandene)

| Funktion | Modus | Plattform | Datei | Typ | Test | Status |
|---|---|---|---|---|---|---|
| Teardown nach 25 play/stop | Shared | iOS, tvOS | `GuevenTubeTests/AuditPlayerTests.swift`, `GuevenTubeTVTests/AuditPlayerTVTests.swift` | Unit | testRapidPlayStopCyclesLeaveNoItemOrNowPlaying | grün |
| Zweiter play ersetzt ersten | Shared | iOS, tvOS | dieselben | Unit | testPlayTwiceKeepsOnlyLatestPlan | grün |
| Kein verspäteter Fehler | Shared | iOS, tvOS | dieselben | Unit | testNoLateErrorAfterRapidCycles | grün |
| Freigabe (Retain-Zyklus) | Shared | iOS, tvOS | dieselben | Unit | testPlayerManagerDeallocatesAfterUse | grün |
| resume/pause ohne Medium | Shared | iOS, tvOS | dieselben | Unit | testResumeWithoutMediaStaysIdle | grün |
| Moduswechsel Video↔Musik, 25 Wechsel | YT/YTM | iOS | `GuevenTubeTests/AuditModeSwitchTests.swift` | Unit | 3 Tests | grün |
| HTTP 401/403/404/429/500/503, Retry-After | Shared | Core (macOS) | `Packages/GuevenCore/Tests/GuevenCoreTests/AuditResilienceTests.swift` | Unit (URLProtocol) | testHttpErrorCodes…, testRetryAfter… | grün |
| Kaputtes/leeres JSON, unerwartete Struktur | Shared | Core | dieselbe | Unit | testCorruptJson…, testParsersTolerate… | grün |
| Fokus-Fallen Start/Suche/Mediathek/Konto | YT+YTM | tvOS | `GuevenTubeTVUITests/AuditFocusTests.swift` | XCUITest (Remote) | 4× testNoFocusTrapOn… | grün |
| Leiste links/rechts, Tastenstress | Shared | tvOS | dieselbe | XCUITest | testHorizontalTabBarRoundTrip, testRandomRemoteInputKeepsAppAlive | grün |
| Backoff 429/5xx, 401-Refresh, 403 | Shared | Core | `InnerTubeServiceTests.swift:99-176` (vorhanden) | Unit | testBackoff…, test401…, 403 | grün |
| Stream-Auflösung, Parser, Queue, Downloads, SponsorBlock | Shared | Core | 45 Dateien in `Tests/GuevenCoreTests` (vorhanden) | Unit | 479 Tests | grün |

**Nicht abgedeckt (Lücken):** Mock-HLS-/DASH-Server mit echtem Abspielstart; Gapless, Repeat/Shuffle auf Player-Ebene; Untertitel/Audiospur-Wechsel; Kapitel; Live/DVR; Lyrics; Sleep Timer; PiP; `MPNowPlayingInfoCenter`-Inhalte beim Abspielen und Remote-Command-Reaktionen; Interruption/Route-Wechsel (Observer in `PlayerManager.swift:68-97` existieren, ungetestet); Offline-Downloads; Persistenz über Neustart und korrupter Cache; iOS-UI ohne Live-Netz; Fokus in Player, Queue-Drawer, Lyrics, Qualitätsmenü; Menu-Taste; Fokus-Wiederherstellung nach Modal/Player. Der Nachweis „niemals zwei Streams gleichzeitig" fehlt: `AuditModeSwitchTests` prüft nur Zustand von `AppModel`/`PlayerManager`, nicht Audio-Ausgabe.

## 3. Befunde

| ID | Stufe | Plattform | Ort | Beleg | Ursache / Vorschlag |
|---|---|---|---|---|---|
| F1 | MEDIUM | CI/Toolchain (macos-26, Xcode 26.6) | `swift test --enable-code-coverage` | Signal 6 "freed pointer was not the last allocation" mit Abdeckung auf Xcode 26.6. Die erste Zuordnung zu `SponsorBlockClientTests` war falsch (verschachtelte Log-Ausgabe). Einzelläufe in Run 49634386855/49636352052/49638451585: `StreamResolverTests/testAccountRoutesComeFirstForOAuthProfiles` und `…/testSabrOnlyResponseIsReportedAsSabrKind` stürzen jeweils allein ab; `SponsorBlockClientTests` allein läuft grün. Ohne Abdeckung: 479 Tests, 0 Fehler. | Ursache: Laufzeitfehler der Swift-Task-Allokation mit Abdeckungs-Instrumentierung im Resolver-Pfad [wahrscheinlich Compiler-/Toolchain-Fehler, nicht belegt]. Zwei Umbau-Versuche in `PlaybackRoutes.swift` (Race ohne lokale Funktion; `withTimeoutOrNil` ohne `defer`) halfen nicht und wurden zurückgenommen. Das blockierende Abdeckungs-Gate (`coverage-core`, `ios.yml`) läuft auf macos-15 und ist grün. |
| F2 | HIGH | iOS, tvOS | `scripts/inject-secrets.sh`, `GuevenCore/BuildSecrets.swift` | Release-IPAs sollen die Kennungen enthalten (öffentliches Repo), die v0.2.12-IPAs enthielten aber **KEINE**: `YT_TV_CLIENT_ID`, `YT_TV_CLIENT_SECRET`, `YT_WEB_API_KEY` waren im Lauf 51043862194 leer (ebenso in den geprüften Läufen 50962156409 und 50516461588) | Folge: kein PO-Token auf dem iPhone, kein OAuth-Rückfall. Release-Läufe brechen jetzt bei leerem Wert ab (`REQUIRE_SECRETS`); die drei Repository-Secrets müssen gesetzt werden. Das Einbetten bleibt bewusste Entscheidung des Inhabers; Risiko bleibt Missbrauch/Sperre der Kennungen. |
| F3 | MEDIUM | tvOS | `GuevenTubeTV/TVEnvironment.swift:42` | Bibliothek liegt in `cachesDirectory` | tvOS darf Caches löschen; Bibliothek/Verlauf kann ohne Warnung verschwinden. tvOS erlaubt keine dauerhafte lokale Ablage; Vorschlag: iCloud-Key-Value/CloudKit oder Hinweis in der UI. |
| F4 | MEDIUM | iOS, tvOS | `.github/workflows/ios.yml` (Kommentar „Netz: echtes YouTube", Jobs `ui-ios`, `ui-tvos`), `GuevenTubeUITests/GuevenTubeUITests.swift:42-60`, `GuevenTubeTVUITests/GuevenTubeTVUITests.swift:54` | Vorhandene UI-Tests (Suche, Video-/Musikwiedergabe) benötigen Live-YouTube | Verstößt gegen die Regel „kein Live-Netz in CI". Deshalb nicht im Audit-Workflow. Vorschlag: Mock-Server per Startargument, Fixtures. |
| F5 | LOW | iOS, tvOS | `GuevenTube/App/Playback/PlayerManager.swift` (`remoteTargets`, ca. Zeile 497-519; `deinit` ca. Zeile 91) | `deinit` entfernt nur den Zeitbeobachter, nicht die Remote-Command-Targets | Handler bleiben im `MPRemoteCommandCenter` registriert (leeren dank `weak self` nichts, wachsen aber pro Instanz) [wahrscheinlich]; kein Test. |
| F6 | LOW | CI | `.github/workflows/apple-full-audit-v27.yml` | Ohne `shell: bash` lief `run` ohne `pipefail`; `| tee` verdeckte Fehler (Job 152712922630 war grün bei 4 fehlgeschlagenen Tests; der Core-Absturz F1 war vorher verdeckt) | Behoben (`defaults.run.shell: bash`). Gilt vermutlich auch für `ios.yml`, dort nicht geändert. |
| F7 | INFO | iOS | `project.yml` (Deployment-Target 17.0); frühere Arbeit | iOS-27-APIs sind per `#if compiler(>=6.4)` abgesichert und wurden nie kompiliert (CI: Xcode 26) | Erst mit Xcode-27-Runner prüfbar. |

**Zu F6 (Korrektur eines Tests):** Die vier Fokus-Tests schlugen anfangs fehl (Lauf 49592352900, `AuditFocusTests.swift:28`). Ich habe die Prüfung angepasst, weil die obere Leiste zwei Zeilen hat (Video|Musik über den Reitern, vgl. vorhandenen Test `GuevenTubeTVUITests.swift:36`). Das ist eine Testkorrektur, kein App-Fix. Lauf 49594942867: 6/6 grün. Ob zuvor wirklich der Fokus auf der Welt-Leiste lag, habe ich nicht separat belegt.

### Status der Befunde (Entscheidung des Inhabers: F1–F4 und F7 bleiben offen, Stand wird nach `main` übernommen)

| ID | Status |
|---|---|
| F1 | Ursache eingegrenzt (Toolchain, Resolver-Tests mit Abdeckung auf Xcode 26.6), kein App-Fehler belegt; Umgehung: Abdeckungs-Gate bleibt auf macos-15, Audit-Lauf zeigt Abdeckungs-Schritt als Diagnose. Compiler-Meldung an Apple (Feedback) offen |
| F2 | offen: Repository-Secrets fehlen (v0.2.12 ohne Kennungen), bis dahin schlägt jeder Release-Lauf absichtlich fehl; Einbetten bleibt bewusste Entscheidung, keine Rotation |
| F3 | teilweise behoben: Hinweis in der tvOS-Mediathek (`TVLibraryView.swift`); Ursache bleibt (Caches, kein dauerhafter Speicher auf sideloadetem Apple TV [wahrscheinlich]). Export/Import nicht umgesetzt (tvOS ohne Dateiauswahl). Nur per CI kompiliert, optisch nicht geprüft |
| F4 | teilweise behoben: `-offlineMock YES` (`OfflineMockTransport`, 2 Core-Tests) liefert feste Suchtreffer; Offline-UI-Tests grün (iOS 26.5 `testSearchShowsFixedResultsOffline`, tvOS ebenso, Run 49641189170). Wiedergabe-, Video- und Musik-UI-Tests (`testVideoPlaybackStartsWithoutError`, `testMusicPlaybackAndNext`) brauchen weiter echtes YouTube und bleiben Live-Tests (`ios.yml`) |
| F5 | behoben: `PlayerManager.deinit` entfernt die Remote-Command-Targets; Lauf 49612785128 grün; kein eigener Test möglich |
| F6 | behoben in Audit-Workflow und `ios.yml` (`shell: bash` mit pipefail); das Coverage-Gate in `ios.yml` kann jetzt erstmals wirklich rot werden |
| F7 | offen (Xcode-27-Runner fehlt) |

## 4. Simulator vs. echte Hardware

**Auf GitHub (Simulator 26.5) automatisiert verifiziert:** Core-Logik (479 Tests), Player-Zustandsautomat und Teardown, Moduswechsel-Zustand, HTTP-Fehlerverhalten, Parser-Robustheit, tvOS-Fokus-Wege in 4 Reitern, Zufalls-Tastenstress.

**Nur auf Gerät prüfbar (nicht verifiziert):**
- echte Wiedergabe (Bild + Ton), Gapless, Audio-Drift, doppelte Musiklänge (Diagnosezeile im Player noch ohne Messwerte vom Nutzer)
- Hintergrund-Audio, Sperrbildschirm, AirPlay, Bluetooth-/Kopfhörer-Trennung, Anrufunterbrechung
- PiP, Rotation
- Siri-Remote-Haptik und echter Fokus im Player/Queue/Lyrics
- tvOS-Speicherbereinigung der Caches
- Anmeldung/OAuth, TV-Abos (Format der YouTube-TV-Antwort ungeprüft)
- **alles unter iOS 27 / tvOS 27**
