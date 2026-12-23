require 'opal'

require_relative 'particles'
require_relative 'noise'

# Dust, thruster glow and exhaust smoke for locomotion events.
class Effects
    DUST = [ 0.50, 0.42, 0.32 ]
    SMOKE = [ 0.30, 0.30, 0.32 ]
    THRUST = [ 1.6, 2.4, 4.5 ]

    def initialize(scene)
        @random = SeededRandom.new(99)

        @dust = Particles.new(scene, 500, false)
        @glow = Particles.new(scene, 200, true)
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

        @dust.update(dt)
        @glow.update(dt)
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

    def linear(color)
        color.map { |channel| channel ** 2.2 }
    end
end
