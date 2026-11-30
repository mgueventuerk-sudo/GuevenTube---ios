# Design System: GuevenTube (tvOS, „Nacht und Rot“)

## Colors
- ink #0F0F10 (Hintergrund), roter Schein oben links (accent @16 %)
- accent #FF0033 dunkel / #CC0029 hell (`GT.accent`), nur Fokusring, Fortschritt, aktive Toggles
- glass = weiß @7 % (Zeilen), Fokus weiß @14 %
- live #CC0000, secondary = system secondary

## Typography
System-Schrift (SF). Abschnitt 34 pt bold, Tracking 0.3. Karte `.callout` semibold, Meta `.caption`.

## Elevation & Shape
Ecken 18 pt (Bild), 20 pt (Zeilen). Fokus: Scale 1.09 (Karte) / 1.03 (Zeile), Ring 4 pt accent, Glow r24–30. Feder response 0.32 / damping 0.74.

## Components
TVVideoCard (420 pt breit), TVShelfRow (Rand 80 pt, Abstand 40), TVSongRow (Cover 96 pt), TVThumb, TVCardStyle, TVRowStyle, Now-Playing (Cover 560 pt links, Warteschlange/Songtext rechts).

## Do / Don't
- Do: Seitenrand 80 pt, Fokus immer sichtbar, Tasten-Icons mit Beschriftung.
- Don't: Text < 29 pt, rote Flächen, Fokus nur per Farbe, Stepper/Slider (nicht auf tvOS).
