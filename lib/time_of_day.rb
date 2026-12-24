require 'opal'

require 'lib/js/window'

require_relative 'noise'

# Time of day and weather, turned into lighting parameters.
# Colours are sRGB triplets; keyframes are indexed by sun elevation in degrees.
class TimeOfDay
    PRESETS = {
        'Digit1' => [ 'mezzogiorno sereno', 12.5, 0.05 ],
        'Digit2' => [ 'tramonto', 17.7, 0.2 ],
        'Digit3' => [ 'notte', 23.5, 0.1 ],
        'Digit4' => [ 'mattino nebbioso', 8.0, 0.85 ]
    }

    START_PRESET = 'Digit2'

    KEYS = [
        {
            elevation: -20, sun_color: [ 0.55, 0.65, 1.0 ], sun_intensity: 0.45,
            hemisphere_sky: [ 0.18, 0.22, 0.36 ], hemisphere_ground: [ 0.04, 0.04, 0.05 ], hemisphere_intensity: 0.6,
            fog_color: [ 0.05, 0.065, 0.1 ], fog_density: 0.001, exposure: 2.4, environment: 1.0,
            saturation: 0.7, contrast: 1.08, lift: [ 0.0, 0.01, 0.03 ], gain: [ 0.9, 0.96, 1.1 ], bloom: 0.5
        },
        {
            elevation: -6, sun_color: [ 0.6, 0.65, 0.9 ], sun_intensity: 0.1,
            hemisphere_sky: [ 0.35, 0.4, 0.6 ], hemisphere_ground: [ 0.08, 0.07, 0.07 ], hemisphere_intensity: 0.55,
            fog_color: [ 0.24, 0.26, 0.37 ], fog_density: 0.0012, exposure: 2.0, environment: 0.8,
            saturation: 0.85, contrast: 1.05, lift: [ 0.01, 0.01, 0.03 ], gain: [ 0.95, 0.97, 1.08 ], bloom: 0.45
        },
        {
            elevation: -3, sun_color: [ 0.9, 0.5, 0.35 ], sun_intensity: 0.0,
            hemisphere_sky: [ 0.45, 0.42, 0.55 ], hemisphere_ground: [ 0.1, 0.08, 0.07 ], hemisphere_intensity: 0.5,
            fog_color: [ 0.45, 0.36, 0.38 ], fog_density: 0.0012, exposure: 1.8, environment: 0.7,
            saturation: 0.95, contrast: 1.05, lift: [ 0.015, 0.005, 0.02 ], gain: [ 1.02, 0.97, 1.0 ], bloom: 0.45
        },
        {
            elevation: 0, sun_color: [ 1.0, 0.45, 0.22 ], sun_intensity: 0.8,
            hemisphere_sky: [ 0.55, 0.47, 0.48 ], hemisphere_ground: [ 0.14, 0.1, 0.08 ], hemisphere_intensity: 0.4,
            fog_color: [ 0.75, 0.52, 0.4 ], fog_density: 0.001, exposure: 1.4, environment: 0.6,
            saturation: 1.05, contrast: 1.06, lift: [ 0.02, 0.005, 0.0 ], gain: [ 1.06, 0.98, 0.92 ], bloom: 0.45
        },
        {
            elevation: 6, sun_color: [ 1.0, 0.62, 0.36 ], sun_intensity: 3.0,
            hemisphere_sky: [ 0.58, 0.6, 0.68 ], hemisphere_ground: [ 0.2, 0.15, 0.11 ], hemisphere_intensity: 0.3,
            fog_color: [ 0.86, 0.68, 0.52 ], fog_density: 0.0008, exposure: 1.05, environment: 0.55,
            saturation: 1.1, contrast: 1.1, lift: [ 0.015, 0.005, 0.0 ], gain: [ 1.05, 1.0, 0.94 ], bloom: 0.4
        },
        {
            elevation: 25, sun_color: [ 1.0, 0.88, 0.76 ], sun_intensity: 3.0,
            hemisphere_sky: [ 0.6, 0.68, 0.8 ], hemisphere_ground: [ 0.24, 0.21, 0.17 ], hemisphere_intensity: 0.25,
            fog_color: [ 0.72, 0.77, 0.84 ], fog_density: 0.0006, exposure: 0.9, environment: 0.5,
            saturation: 1.0, contrast: 1.1, lift: [ 0.0, 0.0, 0.005 ], gain: [ 1.0, 1.0, 1.0 ], bloom: 0.3
        },
        {
            elevation: 60, sun_color: [ 1.0, 0.96, 0.9 ], sun_intensity: 3.4,
            hemisphere_sky: [ 0.62, 0.7, 0.82 ], hemisphere_ground: [ 0.25, 0.23, 0.2 ], hemisphere_intensity: 0.25,
            fog_color: [ 0.7, 0.77, 0.86 ], fog_density: 0.0005, exposure: 0.85, environment: 0.5,
            saturation: 1.0, contrast: 1.1, lift: [ 0.0, 0.0, 0.005 ], gain: [ 1.0, 1.0, 1.0 ], bloom: 0.3
        }
    ]

    attr_accessor :flowing

    attr_reader :hour, :cloudiness, :preset

    def initialize()
        @flowing = false

        apply_preset(requested_preset() || START_PRESET)
    end

    # Developer shortcut: ?preset=1..4 in the URL picks the starting preset.
    def requested_preset()
        match = Window.location.search.match(/preset=(\d)/)

        code = match && "Digit#{match[1]}"

        PRESETS.key?(code) ? code : nil
    end

    def apply_preset(code)
        @preset, @hour, @cloudiness = PRESETS[code]
    end

    def hour=(value)
        @hour = value % 24
        @preset = nil
    end

    def cloudiness=(value)
        @cloudiness = value.clamp(0, 1)
        @preset = nil
    end

    def advance(hours)
        @hour = (@hour + hours) % 24
        @preset = nil
    end

    # Sun rises at 6 in the east (+x), culminates at noon towards +z, sets at 18.
    def sun_direction()
        angle = (@hour - 6) / 12 * Math::PI

        normalize([ Math.cos(angle), Math.sin(angle) * 0.9, 0.35 ])
    end

    def moon_direction()
        angle = (@hour - 18) / 12 * Math::PI

        normalize([ Math.cos(angle), Math.sin(angle) * 0.8, -0.3 ])
    end

    def sample()
        sun = sun_direction()

        elevation = Math.asin(sun[1]) * 180 / Math::PI

        result = interpolate(elevation)

        result[:sun_direction] = sun
        result[:moon_direction] = moon_direction()
        result[:light_direction] = elevation > -3 ? normalize([ sun[0], [ sun[1], 0.04 ].max, sun[2] ]) : result[:moon_direction]
        result[:elevation] = elevation
        result[:cloudiness] = @cloudiness

        apply_clouds(result, elevation)

        result
    end

    private

    def interpolate(elevation)
        elevation = elevation.clamp(KEYS.first[:elevation], KEYS.last[:elevation])

        upper = KEYS.index { |key| key[:elevation] >= elevation } || KEYS.length - 1
        lower = [ upper - 1, 0 ].max

        a = KEYS[lower]
        b = KEYS[upper]

        t = b[:elevation] == a[:elevation] ? 0 : (elevation - a[:elevation]) / (b[:elevation] - a[:elevation])

        result = {}

        a.each do |name, value|
            other = b[name]

            result[name] = value.is_a?(Array) ? Noise.mix(value, other, t) : Noise.lerp(value, other, t)
        end

        result
    end

    def apply_clouds(result, elevation)
        clouds = @cloudiness

        result[:sun_intensity] *= 1 - 0.85 * clouds
        result[:hemisphere_intensity] *= 1 + 1.4 * clouds
        result[:fog_density] *= 1 + 5 * clouds
        result[:fog_color] = desaturate(result[:fog_color], 0.7 * clouds)
        result[:hemisphere_sky] = desaturate(result[:hemisphere_sky], 0.6 * clouds)
        result[:saturation] *= 1 - 0.35 * clouds
        result[:exposure] *= 1 + 0.3 * clouds

        result[:stars] = (1 - Noise.smoothstep(-12, -4, elevation)) * (1 - clouds)
        result[:turbidity] = 2 + 12 * clouds
        result[:rayleigh] = (1 + 2 * (1 - Noise.smoothstep(0, 25, elevation))) * (1 - 0.6 * clouds)
        result[:mie] = 0.004 + 0.03 * clouds
    end

    def desaturate(color, amount)
        luma = color[0] * 0.2126 + color[1] * 0.7152 + color[2] * 0.0722

        Noise.mix(color, [ luma, luma, luma ], amount)
    end

    def normalize(vector)
        length = Math.sqrt(vector[0] * vector[0] + vector[1] * vector[1] + vector[2] * vector[2])

        [ vector[0] / length, vector[1] / length, vector[2] / length ]
    end
end
