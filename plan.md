Du bist ein Senior Godot Game Developer. Baue einen spielbaren 3D-Physik-Prototypen in Godot 4.x: Ein Foilboard mit Rider schwimmt anfangs auf einer Wasserfläche (Wasser ist eine Ebene water_y=0). Durch Pumpen per Tastatur soll das System Geschwindigkeit aufbauen und bei korrekter Frequenz/Technik so viel Lift erzeugen, dass das Board aus dem Wasser steigt (Foiling). Falsches Pumpen (zu langsam/zu schnell, zu hoher AoA → Stall, zu geringe Tiefe → Ventilation) führt zu Speed-Drop und ggf. Sturz ins Wasser.

Referenzmodell (zur Orientierung)

Orientiere dich am quasi-steady Ansatz aus https://lsegessemann.github.io/foilphysics/
:

Heave/Pitch sinusförmig gekoppelt über Phase Shift

AoA = Pitch − FlightPathAngle

CL ≈ (2π α)/(1+2/AR)

CD = CD0 + k·CL², k≈1/(πAR)

Stall ab ~13°: Lift saturiert, Drag stark erhöht

Ventilation nahe Oberfläche: Lift wird „penalized“ (bei Breach z>0 kein „Power über Wasser“)

Szene / Nodes (Godot)

FoilBoard.tscn

RigidBody3D root: BoardBody

CollisionShape3D (Box/Capsule)

Marker3D FoilFrontPoint (z.B. 0.8m unter Board)

Marker3D FoilStabPoint (optional hinten/unten)

CanvasLayer DebugHUD (Labels)

Welt:

WaterPlane Mesh bei y=0 (nur visuell)

Input / Controls

Pump (Tap-Modus, Standard):

SPACE = Tap-Pump

Miss Intervalle zwischen Taps, bilde gleitenden Mittelwert über die letzten 4–6 Taps → pump_freq_hz

pump_quality (0..1) ist hoch, wenn freq im Zielband (z.B. 1.2–2.2 Hz), Peak um ~1.5–1.8 Hz

Ein Tap startet eine Pump-Phase (Downstroke Start) und lässt die Phase 1–2 Perioden laufen, dann fade out.

Trim / Gewicht verlagern:

W/S verschiebt Rider-Offset vor/zurück → beeinflusst Pitch Trim (Nase runter/hoch).

Steering:

A/D kleine Yaw-Torque (leicht, nicht arcade).

Physikmodell (Kräfte)

Wasseroberfläche: water_y=0

Geschwindigkeit v, forward speed U aus dot(v, forward)

Flight path angle γ = atan(vz / max(U,0.1))

AoA α = pitch − γ

Lift/Drag nach CL/CD-Modell; Kräfte am Foil-Point mit apply_force()

Stall: wenn abs(α) > stall_deg → CL clamp/saturate, CD stark rauf

Ventilation: wenn foil_depth < vent_depth → Lift skaliert runter, Drag leicht rauf; wenn foil_depth <= 0 Lift=0

Buoyancy / Displacement: solange nicht foiling: Board-Auftrieb grob nach Eintauchtiefe + hoher Hull-Drag

Foiling: wenn Lift nahe Gewicht und U über Takeoff-Schwelle → Hull-Drag stark reduzieren (Board „aus Wasser“)

DebugHUD (Pflicht)

Live anzeigen:
Speed, Pump-Freq, Pitch, AoA, Lift, Drag, Foil-Depth, Flags: STALL / VENT / FOILING.

Deliverables (Claude soll liefern)

FoilBoard.gd (GDScript) für RigidBody3D inkl. Export-Parameter, Input, Force-Berechnung, Buoyancy-Regime, Debug-Werte

DebugHUD.gd (Labels updaten)

Kurze README-Kommentare: welche Parameter zuerst tunen

Parameter-Startkonfiguration (funktionierender Baseline-Stand)

Diese Werte sind so gewählt, dass du schnell ein „erstes Gefühl“ bekommst und sie entsprechen sehr nah den Defaults der Referenz-Sim.

A) “Gear” / Setup

rider_mass_kg = 70.0

foil_setup_mass_kg = 6.0

total_mass_kg = rider_mass_kg + foil_setup_mass_kg (BoardBody.mass)

Front Wing

wing_area_m2 = 0.135 (1350 cm²)

wing_AR = 13.9

wing_cd0 = 0.013

Stabilizer (optional aber empfohlen für Pitch-Stabilität)

stab_area_m2 = 0.012 (120 cm²)

stab_AR = 8.0

stab_angle_deg = -1.0

Geometrie

fuselage_length_m = 0.60

rider_offset_m = 0.00 (Start neutral)

B) Pump-Startwerte

initial_speed_mps = 4.72 (17.0 km/h)

pump_freq_hz_default = 1.49

pump_amplitude_m = 0.11

front_wing_pitch_trim_deg = 4.9

phase_shift_deg = 90

riding_depth_m = 0.20 (Foil-Tiefe unter Oberfläche)

Zielband für Tap-Pump Quality

target_freq_min_hz = 1.2

target_freq_peak_hz = 1.6 (Sweetspot)

target_freq_max_hz = 2.2

C) Stall / Ventilation / Water

stall_deg = 13.0

vent_depth_m = 0.15 (unterhalb davon Lift schnell verlieren)

water_density = 1000.0 (kg/m³, fix)

D) Dynamics-Feeling (Rider “Swing Weight”)

swing_ratio = 0.40 (Anteil Rider-Masse, die als „moving mass“ wirkt)

system_elasticity = 0.0 (erstmal aus)

enable_added_mass = true (Start: an)

E) Godot-spezifische Startwerte (damit es nicht “explodiert”)

linear_damp_displacement = 1.5 (wenn Board im Wasser)

linear_damp_foiling = 0.1 (wenn Board aus Wasser)

angular_damp = 1.0

Hull-Drag im Wasser: relativ hoch starten (z.B. quad drag factor 8–15), damit es sich „wässrig“ anfühlt.

-----
Pump-Mechanik (HOLD)

SPACE gedrückt halten → Pump-Oszillator aktiv

SPACE loslassen → Phase friert ein & fadet sanft aus

Es gibt keine diskreten Impulse, sondern eine kontinuierliche Sinusbewegung

Pump-Signal

Während SPACE gehalten wird:

phase += omega * delta
omega = 2π * pump_frequency_hz


Verwende die Phase für:

Heave (vertikale Bewegung / Rider-Druck)

Pitch-Modulation (Nase rauf/runter)

2. Pump-Kinematik (entscheidend!)

Pumpen ist kein Teleport, sondern erzeugt Kräfte & Drehmomente:

Heave (Downstroke relevant)

Nur die Downstroke-Phase (sin(phase) < 0) darf aktiv drücken

Erzeuge eine zusätzliche Kraft nach unten (Rider drückt Board ins Wasser)

heave_force = -down * pump_force * abs(sin(phase))

Pitch-Kopplung

Pitch folgt einer Zielkurve:

pitch_target = pitch_trim + pitch_amplitude * cos(phase + phase_shift)


Verwende PD-Torque, kein hartes Setzen

3. Aerodynamik / Hydrodynamik (Foil)
Grundgrößen

Vorwärtsgeschwindigkeit U

Vertikalgeschwindigkeit vz

Flight Path Angle:

gamma = atan(vz / max(U, 0.1))

Angle of Attack
alpha = pitch - gamma

Lift / Drag
CL = (2π * alpha) / (1 + 2 / AR)
CD = CD0 + (1 / (π * AR)) * CL²

Lift = 0.5 * rho * V² * S * CL
Drag = 0.5 * rho * V² * S * CD


Lift wirkt nach Board-Up

Drag entgegen der Bewegungsrichtung

Kräfte werden am FoilFrontPoint applied

4. Stall & Ventilation (extrem wichtig fürs Feeling)
Stall

Wenn:

abs(alpha) > stall_deg


Dann:

CL clampen / leicht reduzieren

CD massiv erhöhen (×4–8)

Debug-Flag: STALL

Ventilation

foil_depth = water_y - foil_y

Wenn foil_depth < vent_depth:

Lift mit smoothstep stark reduzieren

Drag leicht erhöhen

Wenn foil_depth <= 0:

Lift = 0

Flag: VENT

5. Zwei Fahrzustände
A) Displacement Mode (Board schwimmt)

Auftriebskraft für Board (grob)

Hoher Hull-Drag

Pumpen baut langsam Speed auf

B) Foiling Mode

Aktiv wenn:

Lift > 0.95 * weight
AND U > takeoff_speed
AND foil_depth > 0.05


Dann:

Hull-Drag stark reduzieren

Board stabilisiert sich über Foil-Lift

Höhe hängt von Speed + Pitch ab

6. Debug HUD (Pflicht)

Live anzeigen:

Speed (km/h)

Pitch (deg)

AoA (deg)

Pump Frequency (Hz)

Lift / Weight Ratio

Foil Depth (m)

Flags: FOILING | STALL | VENT

🔧 Start-Parameter (SPACE-Hold optimiert)

Diese Werte führen sehr zuverlässig zum ersten Takeoff.

Masse
rider_mass = 70.0
board_mass = 6.0
total_mass = 76.0

Foil (Front Wing)
foil_area = 0.135        # m² (1350 cm²)
foil_AR = 13.9
foil_cd0 = 0.013

Stabilizer (empfohlen!)
stab_area = 0.012        # m²
stab_AR = 8.0
stab_angle_deg = -1.0
fuselage_length = 0.6

Pump (HOLD)
pump_frequency_hz = 1.5        # Sweetspot
pump_amplitude_m = 0.11
pump_force = 900.0             # N (Rider-Downforce)
pitch_amplitude_deg = 6.0
pitch_trim_deg = 4.5
phase_shift_deg = 90

Wasser / Physik
water_density = 1000.0
stall_deg = 13.0
vent_depth = 0.15
takeoff_speed = 3.0            # m/s

Godot Damping
linear_damp_displacement = 1.5
linear_damp_foiling = 0.1
angular_damp = 1.0

✅ Erwartetes Verhalten (Sanity Check)

Start: Board schwimmt ruhig

SPACE halten:

Board beginnt leicht zu nicken

Speed steigt langsam

Lift nähert sich Gewicht

Nach ~5–10 Sekunden:

Board hebt ab

Hull-Drag fällt

FOILING Flag aktiv

Zu viel Pitch / zu geringe Tiefe:

STALL oder VENT

Speed Drop

Splash 💦
