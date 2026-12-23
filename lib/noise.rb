require 'opal'

module Noise
    def self.cell(ix, iz)
        value = Math.sin(ix * 127.1 + iz * 311.7) * 43758.5453

        value - value.floor
    end

    # Smooth value noise in -1..1.
    def self.value(x, z)
        ix = x.floor
        iz = z.floor

        fx = x - ix
        fz = z - iz

        ux = fx * fx * (3 - 2 * fx)
        uz = fz * fz * (3 - 2 * fz)

        a = cell(ix, iz)
        b = cell(ix + 1, iz)
        c = cell(ix, iz + 1)
        d = cell(ix + 1, iz + 1)

        (a + (b - a) * ux + (c - a) * uz + (a - b - c + d) * ux * uz) * 2 - 1
    end

    def self.fbm(x, z, octaves)
        sum = 0
        amplitude = 0.5
        frequency = 1
        octave = 0

        while octave < octaves
            sum += amplitude * value(x * frequency, z * frequency)

            frequency *= 2.03
            amplitude *= 0.5
            octave += 1
        end

        sum
    end

    # Sharp crests, used for mountain ridges. Range 0..1.
    def self.ridged(x, z, octaves)
        sum = 0
        amplitude = 0.5
        frequency = 1
        octave = 0

        while octave < octaves
            ridge = 1 - value(x * frequency, z * frequency).abs

            sum += amplitude * ridge * ridge

            frequency *= 2.03
            amplitude *= 0.5
            octave += 1
        end

        sum
    end

    def self.smoothstep(edge0, edge1, x)
        t = ((x - edge0) / (edge1 - edge0)).clamp(0, 1)

        t * t * (3 - 2 * t)
    end

    def self.lerp(a, b, t)
        a + (b - a) * t
    end

    def self.mix(a, b, t)
        [ lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t) ]
    end
end

# Deterministic random numbers, so the world is the same on every load.
class SeededRandom
    MODULUS = 2147483647

    def initialize(seed)
        @state = seed % MODULUS

        @state += MODULUS - 1 if @state <= 0
    end

    def next_float()
        @state = (@state * 16807) % MODULUS

        (@state - 1) / (MODULUS - 1)
    end

    def range(min, max)
        min + (max - min) * next_float()
    end
end
