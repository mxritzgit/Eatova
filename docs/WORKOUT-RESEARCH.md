# Wie Eatova eine Übung im laufenden Training zeigt

Stand 29. Dezember 2026

Die Übung läuft vor dem ersten Satz direkt über den Eingaben. Wer die Bewegung
kennt, kann den Satz sofort protokollieren. Wer sie genauer ansehen möchte,
öffnet die Detailansicht mit Zeitlupe, zweitem Blickwinkel und Anleitung.
Die Pause nach einem Übungswechsel zeigt bereits die nächste Bewegung.

## Was wir verglichen haben

Die Recherche stützt sich auf die Produktseiten, Hilfen und Abbildungen der
Anbieter. Sie beschreibt beobachtete Funktionen. Eigene Nutzertests mit den
Fremd-Apps oder ein Vergleich ihrer Erfolgsquoten waren nicht Teil der Prüfung.

| Quelle | Beobachtung | Entscheidung für Eatova |
| --- | --- | --- |
| [Peloton Strength+](https://www.onepeloton.com/blog/peloton-strength-plus-app) | Die Anleitung begleitet die jeweilige Übung. | Die Bewegung erhält oben eine eigene Fläche. Texte verdecken weder Hände noch Füße. |
| [Hevy](https://www.hevyapp.com/features/track-workouts/) | Die Bestätigung einer Satzzeile kann die Pause starten. | Die aktive Zeile ist hervorgehoben. Ein Tipp bestätigt die sichtbaren Werte. |
| [Strong](https://help.strongapp.io/article/231-rest-timer) | Die Pausenuhr lässt sich vergrößern. | Die kleine Leiste lässt die Übung sichtbar. Die große Uhr eignet sich zum Ablesen aus der Entfernung. |
| [Fitbod](https://help.fitbod.me/hc/en-us/articles/30721437384215-How-to-Navigate-the-Exercise-Details-Screen) | Übungsdetails verbinden Bewegung und Satzwerte. | Gewicht und Wiederholungen bleiben erreichbar. Für die laufende Vorschau ist kein weiterer Aufruf nötig. |
| [Ladder](https://www.joinladder.com/help-center/ladder-workouts-and-settings) | Die Demo kann bei stehender Uhr weiterlaufen. | Das Pausieren der Bewegung verändert keine Trainingszeit. „Timer starten“ kennzeichnet den Beginn einer einzelnen Zeitübung. |
| [Centr](https://help.centr.com/en-US/how-do-i-log-weights-and-reps-3233624) | Vorherige Gewichte helfen bei der Eingabe. | Die letzte Leistung und das Übernehmen eines Werts bleiben im Satzprotokoll verfügbar. |
| [Apple Fitness+](https://support.apple.com/guide/fitness-plus/customize-experience-a-workout-meditation-apd12f665e17/ios) | Intervall und Gesamtzeit sind getrennte Anzeigen. | Die aktuelle Restzeit ist groß. Gesamtzeit und Satzfortschritt stehen in der Kopfzeile. |

## Auswahl der Aufnahmen

Maßstab waren die 30 konkreten [Übungsvarianten](TRAINING_EXERCISES.md).
Geprüft wurden Gerät, Ausgangsposition, Bewegung, Kamerawinkel, Qualität der
Schleife und Hinweise zur erlaubten Nutzung in einer kommerziellen Offline-App.
Die Stichprobe umfasste 42 Videodateien mit technischen Metadaten und
Sichtprüfungen an mehreren Zeitpunkten. Davon zeigten 30 echte Menschen.

| Quelle | Stichprobe | Entscheidender Befund |
| --- | ---: | --- |
| [wger](https://wger.de/api/v2/video/?limit=1000) | 25 | Der Katalog weist [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) aus. Einige Übungen erfordern andere Geräte, etwa eine Langhantel bei der Kniebeuge. Für erkennbare weitere Studiobesucher fanden wir im Datensatz keine dokumentierten Freigaben. |
| [Coverr](https://coverr.co/license) | 3 | Beim [Hampelmann](https://coverr.co/videos/jumping-jacks-ts0zfkd0xk) schwenkt die Kamera. Beim [Liegestütz](https://coverr.co/videos/a-man-doing-push-ups-uxcb8cyu50) erschwert die Perspektive den Blick auf die Rumpflinie. |
| [Your Move](https://ymove.app/free-exercise-videos) | 2 | Einheitliches Hochformat mit Wasserzeichen. Die freie Auswahl deckte die Varianten nur teilweise ab. Für weitere Videos gelten [gesonderte Bedingungen](https://ymove.app/terms-and-conditions). |
| [GymPlan](https://github.com/namnq/workout-free-videos#-provenance--rights-notice) | 12 | Der Anbieter kennzeichnet die Videos als synthetisch. Einzelne Abläufe und verwendete Hilfsmittel weichen von denen in Eatova ab. |

Unter den geprüften Angeboten haben wir keine gefilmte Serie gefunden, die
durchgängig die passenden Varianten, Perspektiven und ausreichend dokumentierte
Weiterverwendungsrechte vereint. Fehlende öffentliche Belege erlauben keinen
Rückschluss auf die Einwilligung im Einzelfall. Keine der 42 Dateien wird
mitgeliefert. Die Prüfung ist keine juristische Freigabe fremder Medien.

## Modell und Bewegungen

Das bestehende [Microsoft-Rocketbox-Modell](https://github.com/microsoft/Microsoft-Rocketbox/tree/0943055db6ec570bcef9f2c8b41c9e5467c808f9/Assets/Avatars/Professions/Sports_Male_04)
mit schlichter Sportkleidung bleibt erhalten. Der [MIT-Hinweis](../assets/training/ROCKETBOX-LICENSE.txt)
liegt dem Paket bei. [Mesh2Motion](https://github.com/Mesh2Motion/mesh2motion-app/blob/main/LICENSE-CC0.MD)
bietet frei verwendbare Animationen, aber keine durchgängige Lösung für
diese 30 Übungen mit den jeweils nötigen Griffen und Bodenkontakten.

Für den Hampelmann wurde eine Wiederholung aus Versuch 22/16 des
[CMU Graphics Lab](https://mocap.cs.cmu.edu/) ausgewertet.
Die [BVH-Datei](https://github.com/una-dinosauria/cmu-mocap/blob/09a07f54f3bbb58797325f009282d0b2048a2871/data/022/22_16.bvh)
enthält Messwerte bei 120 Hz. Aus einem Zyklus von 128 Zeitschritten entstanden
16 symmetrische Stützstellen. Die [Animation](../tool/training/movements.py)
öffnet die Ellbogen im Armschwung, passt die Höhe an die Proportionen an
und fixiert die Schuhe bei der Landung. Die übrigen 29 Abläufe sind eigens
animiert. Die [Hinweise zur Konvertierung und Nutzung](https://raw.githubusercontent.com/una-dinosauria/cmu-mocap/09a07f54f3bbb58797325f009282d0b2048a2871/READMEFIRST.txt)
und die [mitgelieferte Quellenangabe](../assets/training/MOTION-CREDITS.txt)
dokumentieren die Herkunft. Die Rohaufzeichnung gehört nicht zum App-Paket.

## Wiedergabe und Abnahme

Blender berechnet die Körperhaltung vorab. Das Smartphone lädt für die
aktuelle Bewegung eine Bildtafel und zeichnet pro Schritt einen Ausschnitt.
Alle 30 Bewegungen und beide Kameras funktionieren offline. Details zu
Erzeugung und Speicherverwaltung stehen in [TRAINING-DESIGN.md](TRAINING-DESIGN.md).

Die lokale Sichtprüfung deckt beide Perspektiven, den Wechsel zur nächsten
Übung, hohe Schriftvergrößerung und Querformat ab. Eine sportfachliche
Abnahme sowie Tests der Bildrate, des Speicherbedarfs und der Akkulast auf
echten iPhones stehen aus. Bei Überkopfbewegungen besonders auf die
Schulterkontur und bei Bodenübungen auf den Kontakt der Hände achten.
