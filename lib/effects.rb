require 'opal'

require 'lib/js/three'

require_relative 'particles'
require_relative 'noise'

# Dust, thruster glow and exhaust smoke for locomotion events; explosions,
# spreading fires with flickering light, and the battle haze they leave.
class Effects
    DUST = [ 0.50, 0.42, 0.32 ]
    SMOKE = [ 0.30, 0.30, 0.32 ]
    THRUST = [ 1.6, 2.4, 4.5 ]

    FLASH = [ 9, 7, 5 ]
    FIREBALL = [ 6, 2.4, 0.7 ]
    FLAME = [ 4, 1.5, 0.35 ]
    SPARK = [ 7, 3.5, 1.2 ]
    BLACK_SMOKE = [ 0.24, 0.22, 0.21 ]

    WIND = [ 1.2, 0, 0.6 ]

    EMBER = [ 5, 1.6, 0.3 ]
    CRATER_SMOKE = [ 0.20, 0.18, 0.17 ]

    FIRE_LIGHTS = 4
    MAX_FIRES = 14
    FIRE_LIGHT_INTENSITY = 160

    attr_reader :haze

    # Fires may start new fires nearby (debug menu can turn it off).
    attr_accessor :spreading

    def initialize(scene)
        @random = SeededRandom.new(99)

        @dust = Particles.new(scene, 1600, false)
        @glow = Particles.new(scene, 900, true)

        @fires = []
        @smoulders = []
        @haze = 0
        @spreading = true
        @blast_haze = 0

        # Created up front: adding lights later would recompile every material.
        @lights = (0...FIRE_LIGHTS).map do
            light = Three::PointLight.new('hsl(28, 100%, 60%)', 0, 90, 2)

            scene.add(light)

            light
        end
    end

    def fire_count
        @fires.length
    end

    # Puts out every fire and smouldering crater and clears the battle haze.
    def extinguish()
        @fires = []
        @smoulders = []
        @blast_haze = 0
        @haze = 0
    end

    def resize(height, fov)
        @dust.scale(height, fov)
        @glow.scale(height, fov)
    end

    # Dust is unlit, so it takes its brightness and colour from the current light.
    def update(dt, sample)
        sky = linear(sample[:hemisphere_sky])
        sun = linear(sample[:sun_color])

        ambient = sample[:hemisphere_intensity] * 0.8
        direct = sample[:sun_intensity] * 0.15 * [ sample[:light_direction][1], 0.2 ].max

        @dust.tint(sky[0] * ambient + sun[0] * direct, sky[1] * ambient + sun[1] * direct, sky[2] * ambient + sun[2] * direct)

        update_fires(dt)

        @dust.update(dt)
        @glow.update(dt)
    end

    # Flash, fireball, sparks, a smoke column and a dust ring; fires start around the blast.
    def explosion(center, radius)
        x, y, z = center

        8.times do
            @glow.emit([ x, y, z ], [ 0, 0, 0 ], { life: 0.18, size: radius * 1.6, grow: radius * 2.4, alpha: 1, color: FLASH, drag: 0 })
        end

        50.times do
            direction = random_direction(0.2)
            speed = @random.range(6, 16)

            @glow.emit([ x, y, z ], scale(direction, speed),
                { life: @random.range(0.35, 0.9), size: @random.range(2.5, 4), grow: @random.range(5, 8), alpha: 0.9, color: FIREBALL, drag: 3.5, lift: 4 })
        end

        60.times do
            direction = random_direction(0.1)

            @glow.emit([ x, y, z ], scale(direction, @random.range(18, 38)),
                { life: @random.range(0.5, 1.2), size: 0.35, grow: 0.15, alpha: 1, color: SPARK, drag: 0.8, lift: -16 })
        end

        45.times do
            direction = random_direction(0.3)

            @dust.emit([ x, y, z ], scale(direction, @random.range(3, 7)),
                { life: @random.range(7, 13), size: @random.range(3, 5), grow: @random.range(12, 18), alpha: 0.38, color: BLACK_SMOKE, drag: 0.7, lift: 1.4 })
        end

        landing(x, y - 1, z, 1.5)

        @blast_haze = [ @blast_haze + 0.4, 0.8 ].min

        (2 + @random.range(0, 3).floor).times do
            angle = @random.range(0, Math::PI * 2)
            distance = @random.range(0, radius * 0.7)

            ignite([ x + Math.cos(angle) * distance, nil, z + Math.sin(angle) * distance ], @random.range(25, 45))
        end
    end

    PARRY_SPARK = [ 5, 6, 9 ]

    # Blade contact: a flash and a spray of sparks (parries are brighter and bluer).
    def clash(position, strength, parry = false)
        color = parry ? PARRY_SPARK : SPARK

        3.times do
            @glow.emit(position, [ 0, 0, 0 ], { life: 0.08, size: 2.5 + 2 * strength, grow: 4 + 3 * strength, alpha: 1, color: parry ? PARRY_SPARK : FLASH, drag: 0 })
        end

        (20 + 30 * strength).round.times do
            direction = random_direction(0.3)

            @glow.emit(position, scale(direction, @random.range(8, 22) * (0.6 + strength)),
                { life: @random.range(0.25, 0.6), size: 0.25, grow: 0.1, alpha: 1, color: color, drag: 1.5, lift: -14 })
        end
    end

    # A dodge through an attack: a faint cold streak.
    def evade(position)
        6.times do
            @glow.emit(position, [ @random.range(-3, 3), @random.range(0, 2), @random.range(-3, 3) ], { life: 0.25, size: 1.2, grow: 2.5, alpha: 0.5, color: THRUST, drag: 3 })
        end
    end

    # A fresh crater: fires on its rim and mounds, and a bowl that smoulders for a long time.
    def crater(x, z, radius)
        (2 + @random.range(0, 2).floor).times do
            angle = @random.range(0, Math::PI * 2)
            distance = radius * @random.range(1.0, 1.8)

            ignite([ x + Math.cos(angle) * distance, nil, z + Math.sin(angle) * distance ], @random.range(20, 40))
        end

        @smoulders << { x: x, z: z, radius: radius, age: 0, life: @random.range(70, 120), smoke: 0 }
    end

    # A fire at (x, ?, z): the height is filled in by the caller's terrain via ground_at.
    def ignite(position, life)
        return if @fires.length >= MAX_FIRES

        @fires << { position: position, age: 0, life: life, smoke: 0, spread: @random.range(2, 5), light: nil }
    end

    # The terrain, used to place fires on the ground.
    def ground=(terrain)
        @terrain = terrain
    end

    def footstep(x, y, z, strength)
        count = (4 + strength * 6).round

        count.times do
            angle = @random.range(0, Math::PI * 2)
            speed = @random.range(1.0, 2.5) * (0.6 + strength)

            @dust.emit([ x, y + 0.2, z ], [ Math.cos(angle) * speed, @random.range(0.3, 1.0), Math.sin(angle) * speed ],
                { life: @random.range(1.2, 2.2), size: 1.2, grow: 3.5 + strength * 2, alpha: 0.28 * (0.5 + strength), color: DUST, drag: 1.8, lift: 0.3 })
        end
    end

    def landing(x, y, z, strength)
        (18 + strength * 16).round.times do
            angle = @random.range(0, Math::PI * 2)
            speed = @random.range(4, 8) * strength

            @dust.emit([ x + Math.cos(angle), y + 0.3, z + Math.sin(angle) ], [ Math.cos(angle) * speed, @random.range(0.5, 1.8), Math.sin(angle) * speed ],
                { life: @random.range(1.8, 3.2), size: 2.0, grow: 6 + strength * 3, alpha: 0.35, color: DUST, drag: 1.6, lift: 0.4 })
        end
    end

    # Downward jets from the feet plus a dust ring on take-off.
    def jump(feet)
        feet.each do |foot|
            6.times do
                @glow.emit([ foot[:x], foot[:y] + 0.2, foot[:z] ], [ @random.range(-0.6, 0.6), @random.range(-9, -5), @random.range(-0.6, 0.6) ],
                    { life: @random.range(0.12, 0.25), size: 1.4, grow: 0.6, alpha: 0.9, color: THRUST, drag: 3 })
            end
        end

        foot = feet[0]

        landing(foot[:x], foot[:y], foot[:z], 0.6)
    end

    # Continuous exhaust from a nozzle while boosting; direction points out of the nozzle.
    def thrust(position, direction, amount)
        2.times do
            spread = [ @random.range(-0.8, 0.8), @random.range(-0.8, 0.8), @random.range(-0.8, 0.8) ]
            speed = @random.range(12, 20)

            velocity = [ direction[0] * speed + spread[0], direction[1] * speed + spread[1], direction[2] * speed + spread[2] ]

            @glow.emit(position, velocity, { life: @random.range(0.06, 0.14), size: 1.1 * amount + 0.3, grow: 0.4, alpha: 0.9, color: THRUST, drag: 4 })
        end

        return unless @random.next_float() < amount

        @dust.emit(position, [ direction[0] * 4, direction[1] * 4 + 0.5, direction[2] * 4 ],
            { life: @random.range(0.8, 1.4), size: 0.8, grow: 3.0, alpha: 0.25, color: SMOKE, drag: 2.0, lift: 0.6 })
    end

    # Dust kicked up by feet skidding during a boost dash.
    def skid(x, y, z, amount)
        return unless @random.next_float() < amount

        @dust.emit([ x, y + 0.1, z ], [ @random.range(-1, 1), @random.range(0.3, 1.2), @random.range(-1, 1) ],
            { life: @random.range(0.8, 1.5), size: 1.0, grow: 3.0, alpha: 0.3, color: DUST, drag: 2.2, lift: 0.3 })
    end

    private

    def update_fires(dt)
        @fires.each do |fire|
            position = fire[:position]

            position[1] ||= @terrain ? @terrain.height_at(position[0], position[2]) + 0.4 : 0

            fire[:age] += dt

            burn(fire, dt)
            spread(fire)
        end

        @fires = @fires.select { |fire| fire[:age] < fire[:life] }

        @smoulders.each { |smoulder| smoulder_step(smoulder, dt) }

        @smoulders = @smoulders.select { |smoulder| smoulder[:age] < smoulder[:life] }

        assign_lights()

        @blast_haze = [ @blast_haze - dt * 0.02, 0 ].max

        target = [ @blast_haze + @fires.length * 0.03, 0.8 ].min

        @haze += (target - @haze) * [ dt * 0.5, 1 ].min
    end

    # Flames and black smoke; both thin out as the fire dies.
    def burn(fire, dt)
        x, y, z = fire[:position]

        strength = 1 - fire[:age] / fire[:life]

        return if strength <= 0

        (1 + strength * 2).round.times do
            @glow.emit([ x + @random.range(-1.2, 1.2), y + @random.range(0, 0.6), z + @random.range(-1.2, 1.2) ],
                [ WIND[0] * 0.3, @random.range(2, 4), WIND[2] * 0.3 ],
                { life: @random.range(0.4, 0.9), size: @random.range(1.4, 2.2) * (0.5 + strength), grow: 0.4, alpha: 0.85, color: FLAME, drag: 1, lift: 2.5 })
        end

        fire[:smoke] -= dt

        return if fire[:smoke] > 0

        fire[:smoke] = 0.09 / [ strength, 0.25 ].max

        @dust.emit([ x + @random.range(-1, 1), y + 1.5, z + @random.range(-1, 1) ], [ WIND[0], @random.range(2, 3), WIND[2] ],
            { life: @random.range(9, 15), size: 2.5, grow: @random.range(10, 15), alpha: 0.22 * strength + 0.08, color: BLACK_SMOKE, drag: 0.25, lift: 0.7 })
    end

    # Smoke wisps from the crater floor, thinning as it cools; embers early on.
    def smoulder_step(smoulder, dt)
        smoulder[:age] += dt
        smoulder[:smoke] -= dt

        heat = 1 - smoulder[:age] / smoulder[:life]

        return if heat <= 0 || smoulder[:smoke] > 0

        smoulder[:smoke] = 0.08 / [ heat, 0.15 ].max

        angle = @random.range(0, Math::PI * 2)
        distance = smoulder[:radius] * 0.6 * Math.sqrt(@random.next_float())

        x = smoulder[:x] + Math.cos(angle) * distance
        z = smoulder[:z] + Math.sin(angle) * distance
        y = @terrain ? @terrain.height_at(x, z) : 0

        @dust.emit([ x, y + 0.5, z ], [ WIND[0] * 0.6, @random.range(1.2, 2.2), WIND[2] * 0.6 ],
            { life: @random.range(8, 14), size: 1.5, grow: @random.range(7, 11), alpha: 0.2 + 0.35 * heat, color: CRATER_SMOKE, drag: 0.3, lift: 0.5 })

        return unless heat > 0.6 && @random.next_float() < 0.5

        @glow.emit([ x, y + 0.2, z ], [ @random.range(-0.5, 0.5), @random.range(1.5, 3.5), @random.range(-0.5, 0.5) ],
            { life: @random.range(0.6, 1.2), size: 0.3, grow: 0.1, alpha: 1, color: EMBER, drag: 0.6, lift: 1 })
    end

    # Fires creep outwards: every few seconds a live fire may start another nearby.
    def spread(fire)
        return if !@spreading || fire[:age] < fire[:spread]

        fire[:spread] += @random.range(3, 6)

        return if @random.next_float() > 0.3 || fire[:age] > fire[:life] * 0.6

        angle = @random.range(0, Math::PI * 2)
        distance = @random.range(4, 8)

        x, _, z = fire[:position]

        ignite([ x + Math.cos(angle) * distance, nil, z + Math.sin(angle) * distance ], @random.range(15, 30))
    end

    # The first fires get the pooled lights; intensity flickers and fades with the fire.
    def assign_lights()
        @lights.each_with_index do |light, index|
            fire = @fires[index]

            unless fire
                light.intensity = 0

                next
            end

            x, y, z = fire[:position]
            strength = 1 - fire[:age] / fire[:life]
            flicker = 0.75 + 0.25 * Noise.value(fire[:age] * 9, index * 13.7)

            light.position.set(x, y + 2.5, z)
            light.intensity = FIRE_LIGHT_INTENSITY * strength * flicker
        end
    end

    def random_direction(upward)
        angle = @random.range(0, Math::PI * 2)
        y = @random.range(-0.2, 1) + upward
        flat = Math.sqrt([ 1 - [ y, 1 ].min ** 2, 0 ].max)

        length = Math.sqrt(flat * flat + y * y)

        [ Math.cos(angle) * flat / length, y / length, Math.sin(angle) * flat / length ]
    end

    def scale(vector, factor)
        [ vector[0] * factor, vector[1] * factor, vector[2] * factor ]
    end

    def linear(color)
        color.map { |channel| channel ** 2.2 }
    end
end
