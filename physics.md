# Pumpfoil Physics Model for Godot 3D Game

## Overview

This document contains the mathematical physics model needed to build a realistic 3D pumpfoil game, extracted from academic research on pumped hydrofoils.

---

## 1. Core Forces Acting on the Hydrofoil System

Four fundamental forces act on a pumpfoil:

1. **Weight Force (Fg)** - Gravity pulling down
2. **Lift Force (Fl)** - Upward force from the hydrofoil
3. **Thrust Force (Ft)** - Forward propulsion from pumping
4. **Drag Force (Fd)** - Resistance from water

---

## 2. Weight Force

```
Fg = M × g
```

Where:
- `M` = Total mass (rider + board + mast + foil) in kg
- `g` = Gravitational acceleration (9.81 m/s²)

---

## 3. Lift Force (Most Important!)

The lift force keeps the rider above water:

```
Fl = 0.5 × ρ × v² × A × Cl
```

Where:
- `ρ` (rho) = Water density (~997 kg/m³ for fresh water, ~1025 kg/m³ for salt water)
- `v` = Velocity of foil relative to water (m/s)
- `A` = Wing area (m²)
- `Cl` = Lift coefficient (depends on angle of attack)

### Lift Coefficient Formula

For a high-aspect-ratio hydrofoil near free surface:

```
Cl = (π × α × [1 + φ(h)]) / (1 + (4π × [1 + φ(h)]) / λ)
```

Where:
- `α` = Angle of attack (in radians)
- `λ` = Aspect ratio (wingspan² / wing_area, typically 6-10 for pumpfoils)
- `φ(h)` = Free surface effect function
- `h` = Submersion depth relative to chord length

### Free Surface Effect Function

```
φ(h) = 1 - exp(-2 × h^0.6)
```

This function ranges from 0 (at surface) to 1 (deep submersion).

### Angle of Attack vs Lift Coefficient Relationship

- Cl increases with angle of attack up to a critical angle (~12-15°)
- Beyond critical angle: **STALL** (lift drops dramatically)
- Typical operating range: 0° to 10° angle of attack

---

## 4. Drag Force

```
Fd = 0.5 × ρ × v² × A × Cd
```

### Total Drag Coefficient Components

```
Cd_total = Cd_viscous + Cd_induced + Cd_wave
```

### Viscous (Friction) Drag

For turbulent flow (Prandtl-Schlichting):
```
Cd_friction = 0.455 / (log₁₀(Re))^2.58
```

For laminar flow (Blasius):
```
Cd_friction = 1.328 / √Re
```

Where Reynolds number:
```
Re = (ρ × v × chord_length) / μ
```
- `μ` = Dynamic viscosity of water (~0.001 Pa·s)

### Induced Drag

```
Cd_induced = Cl² / (π × λ)
```

Where `λ` = aspect ratio

### Wave Drag (at high Froude numbers)

```
Cd_wave ≈ (Cl_2D² / (2 × Fr²)) × exp(-2h/Fr²) × [1 - (2/π) × Fr² × exp(-2h/Fr²)]
```

Where Froude number:
```
Fr = v / √(g × chord_length)
```

---

## 5. Thrust Force from Pumping

The pumping motion generates thrust through oscillating the hydrofoil.

### Equation of Motion (Forced Oscillator)

```
η̈ + 2β × η̇ + κ² × η = δ × η̈₀
```

Where:
- `η` = Vertical displacement of foil (normalized by chord)
- `η₀` = Vertical displacement of rider (pumping motion)
- `β` = Damping coefficient
- `κ` = Natural frequency parameter
- `δ` = Forcing coefficient

### Damping Coefficient

```
β = -Cy_η̇ / (2 × [2M̄(1+μ') - Cy_η̈])
```

### Natural Frequency Parameter

```
κ² = -Cy_η / (2M̄(1+μ') - Cy_η̈)
```

Where:
- `M̄` = Relative density of vehicle = M / (ρ × chord × wing_area)
- `μ'` = Added mass fraction (~0.2)
- `Cy_η` = Derivative of lift coefficient w.r.t. submersion

### Period-Averaged Thrust Coefficient

```
Ct_avg = (π × k² × A₀²) / 4 × [F(k/2)² + G(k/2)²]
```

Where:
- `k` = Strouhal number = (ω × chord) / velocity
- `ω` = Pumping frequency (rad/s)
- `A₀` = Amplitude of foil oscillation
- `F(k)`, `G(k)` = Real and imaginary parts of Theodorsen function

### Theodorsen Function (Simplified)

For game purposes, approximate:
```
F(k) ≈ 1 - 0.165/(1 + 0.335/k) - 0.335/(1 + 0.3/k)
G(k) ≈ -0.165 × (0.335/k)/(1 + 0.335/k) - 0.335 × (0.3/k)/(1 + 0.3/k)
```

### Oscillation Amplitude

```
A₀ = (δ × k² × η₀) / √[(κ² - k²)² + 4β²k²]
```

---

## 6. Simplified Game Physics Model

For a Godot game, use this simplified approach:

### State Variables

```gdscript
var position: Vector3      # World position
var velocity: Vector3      # Current velocity
var pitch: float           # Board pitch angle (radians)
var height: float          # Height above water
var pump_phase: float      # Current phase of pump cycle
```

### Per-Frame Update (Pseudocode)

```gdscript
func _physics_process(delta):
    # 1. Calculate submersion depth
    var h = max(0, (mast_length - height) / chord_length)
    
    # 2. Calculate effective angle of attack
    var alpha = pitch + atan2(velocity.y, velocity.length())
    
    # 3. Calculate lift
    var phi_h = 1.0 - exp(-2.0 * pow(h, 0.6))
    var Cl = calculate_lift_coefficient(alpha, phi_h, aspect_ratio)
    var v_squared = velocity.length_squared()
    var lift = 0.5 * WATER_DENSITY * v_squared * wing_area * Cl
    
    # 4. Calculate drag
    var Cd = calculate_drag_coefficient(Cl, v_squared, h)
    var drag = 0.5 * WATER_DENSITY * v_squared * wing_area * Cd
    
    # 5. Calculate thrust from pumping
    var thrust = calculate_pump_thrust(pump_input, velocity.length())
    
    # 6. Apply forces
    var gravity = mass * GRAVITY
    var net_force = Vector3(
        thrust - drag * velocity.normalized().x,
        lift - gravity,
        -drag * velocity.normalized().z
    )
    
    # 7. Update velocity and position
    velocity += (net_force / mass) * delta
    position += velocity * delta
    
    # 8. Height constraint (can't go below water without crashing)
    if height < min_fly_height:
        handle_crash_or_touchdown()
```

---

## 7. Key Parameters for Realistic Feel

### Typical Pumpfoil Values

| Parameter | Typical Value | Range |
|-----------|---------------|-------|
| Wing area | 0.15-0.23 m² | 0.10-0.30 m² |
| Aspect ratio | 6-10 | 4-12 |
| Chord length | 0.15-0.20 m | 0.12-0.25 m |
| Mast length | 0.60-0.90 m | 0.50-1.00 m |
| Rider mass | 60-100 kg | 40-120 kg |
| Board mass | 3-6 kg | 2-10 kg |
| Cruising speed | 5-8 m/s | 3-12 m/s |
| Pump frequency | 2-3 Hz | 1.5-4 Hz |

### Critical Thresholds

- **Minimum takeoff speed**: ~8-10 km/h (2.2-2.8 m/s)
- **Stall angle**: ~12-15°
- **Optimal pump frequency**: 2-3 Hz
- **Efficient cruising height**: 30-60 cm above water

---

## 8. Stability and Control

### Automatic Depth Stabilization

Near the free surface, the foil has natural stability:
- Moving UP → lift DECREASES → foil descends
- Moving DOWN → lift INCREASES → foil rises

This is captured in the `φ(h)` function.

### Pitch Control

The rider controls pitch by:
- **Leaning forward** → nose down → descend & accelerate
- **Leaning back** → nose up → climb & decelerate (risk of stall!)

### Roll and Yaw

For turns:
- **Roll (banking)** creates lateral lift component
- Yaw is minimal; most turning is from roll

---

## 9. Pumping Mechanics

The pumping motion follows a sinusoidal pattern:

```
rider_height(t) = η₀ × sin(ω × t)
```

### Optimal Pumping

- **Frequency**: Match natural frequency of system (~2-3 Hz)
- **Amplitude**: Larger = more thrust, but more tiring
- **Timing**: Push down at bottom of wave, pull up at top

### Energy Input

```
Power_input = rider_mass × g × η₀ × ω × cos(ω × t)
```

Average power required: ~100-300 Watts (similar to cycling)

---

## 10. Implementation Tips for Godot

### Use Verlet Integration
More stable for this type of physics:
```gdscript
var prev_position = position
position = 2 * position - prev_position + acceleration * delta * delta
velocity = (position - prev_position) / delta
```

### Smooth the Pump Input
Players can't pump perfectly sinusoidally:
```gdscript
pump_value = lerp(pump_value, target_pump, 5.0 * delta)
```

### Add Hydrodynamic Feedback
Make the board "feel" the water:
- Resistance increases with speed
- Turbulence/noise at high speeds
- "Catching" sensation when boarding on waves

### Visual Cues
- Wake/spray effects based on velocity
- Foil cavitation at very high speeds
- Water surface deformation

---

## References

1. Rozhdestvensky, K. "A Simplified Mathematical Model of Pumped Hydrofoils" (2023)
2. Theodorsen, T. "General Theory of Aerodynamic Instability and the Mechanism of Flutter"
3. Pumpfoilers.ch - Physics of a Hydrofoil
4. MDPI Journal of Marine Science and Engineering

---

## Quick Reference Card

```
LIFT:     Fl = 0.5 × ρ × v² × A × Cl
DRAG:     Fd = 0.5 × ρ × v² × A × Cd
WEIGHT:   Fg = M × g
THRUST:   Ft = f(pump_frequency, velocity, angle)

Equilibrium: Fl = Fg (to stay airborne)
             Ft = Fd (to maintain speed)
```
