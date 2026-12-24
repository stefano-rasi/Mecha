require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Heightmap terrain: a flat-ish plain around the spawn, rolling hills,
# and a ring of ridged mountains in the distance.
class Terrain
    SIZE = 2000
    SEGMENTS = 320

    GRASS = [ 0.34, 0.35, 0.24 ]
    DIRT = [ 0.40, 0.35, 0.28 ]
    ROCK = [ 0.44, 0.43, 0.41 ]
    SNOW = [ 0.86, 0.87, 0.90 ]

    attr_reader :mesh, :materials

    def initialize()
        @step = SIZE / SEGMENTS
        @half = SIZE / 2
        @row = SEGMENTS + 1
        @heights = []

        build()
    end

    # Height of the rendered surface at (x, z), interpolated on the same
    # triangles as the mesh so objects sit exactly on the ground.
    def height_at(x, z)
        gx = ((x + @half) / @step).clamp(0, SEGMENTS - 0.0001)
        gz = ((z + @half) / @step).clamp(0, SEGMENTS - 0.0001)

        ix = gx.floor
        iz = gz.floor

        fx = gx - ix
        fz = gz - iz

        h00 = @heights[iz * @row + ix]
        h10 = @heights[iz * @row + ix + 1]
        h01 = @heights[(iz + 1) * @row + ix]
        h11 = @heights[(iz + 1) * @row + ix + 1]

        if fx + fz <= 1
            h00 + (h10 - h00) * fx + (h01 - h00) * fz
        else
            h11 + (h01 - h11) * (1 - fx) + (h10 - h11) * (1 - fz)
        end
    end

    private

    def build()
        sample_heights()

        geometry = Three::BufferGeometry.new()

        positions, colors = vertices()

        geometry.setAttribute('position', Three::Float32BufferAttribute.new(positions, 3))
        geometry.setAttribute('color', Three::Float32BufferAttribute.new(colors, 3))
        geometry.setIndex(indices())
        geometry.computeVertexNormals()

        material = Three::MeshStandardMaterial.new({ vertexColors: true, roughness: 0.95, metalness: 0 })

        @materials = [ material ]

        @mesh = Three::Mesh.new(geometry, material)

        @mesh.receiveShadow = true
    end

    def sample_heights()
        iz = 0

        while iz < @row
            ix = 0

            while ix < @row
                @heights << shape(ix * @step - @half, iz * @step - @half)

                ix += 1
            end

            iz += 1
        end
    end

    def shape(x, z)
        distance = Math.hypot(x, z)

        plain = Noise.smoothstep(50, 260, distance)
        range = Noise.smoothstep(450, 950, distance)

        hills = Noise.fbm(x * 0.0045, z * 0.0045, 5) * 22
        detail = Noise.fbm(x * 0.03, z * 0.03, 3) * 1.6
        mountains = Noise.ridged(x * 0.0016 + 13.7, z * 0.0016 - 4.1, 5) * 170 * range

        hills * (0.15 + 0.85 * plain) + detail * (0.3 + 0.7 * plain) + mountains
    end

    def vertices()
        positions = []
        colors = []

        iz = 0

        while iz < @row
            ix = 0

            while ix < @row
                x = ix * @step - @half
                z = iz * @step - @half

                height = @heights[iz * @row + ix]

                left = @heights[iz * @row + [ ix - 1, 0 ].max]
                right = @heights[iz * @row + [ ix + 1, SEGMENTS ].min]
                up = @heights[[ iz - 1, 0 ].max * @row + ix]
                down = @heights[[ iz + 1, SEGMENTS ].min * @row + ix]

                dx = (right - left) / (2 * @step)
                dz = (down - up) / (2 * @step)

                slope = 1 - 1 / Math.sqrt(1 + dx * dx + dz * dz)

                color = ground_color(x, z, height, slope)

                positions.push(x, height, z)
                colors.push(color[0], color[1], color[2])

                ix += 1
            end

            iz += 1
        end

        [ positions, colors ]
    end

    def ground_color(x, z, height, slope)
        patches = Noise.fbm(x * 0.012 + 50, z * 0.012, 3) * 0.5 + 0.5

        dirt = (Noise.smoothstep(0.08, 0.22, slope) + Noise.smoothstep(0.55, 0.75, patches)).clamp(0, 1)
        rock = Noise.smoothstep(0.22, 0.45, slope)
        snow = Noise.smoothstep(115, 150, height) * (1 - Noise.smoothstep(0.3, 0.5, slope))

        variation = 1 + Noise.value(x * 0.08, z * 0.08) * 0.06

        color = Noise.mix(GRASS, DIRT, dirt)
        color = Noise.mix(color, ROCK, rock)
        color = Noise.mix(color, SNOW, snow)

        # Vertex colours are linear; the palette above is sRGB.
        color.map { |channel| (channel * variation) ** 2.2 }
    end

    def indices()
        indices = []

        iz = 0

        while iz < SEGMENTS
            ix = 0

            while ix < SEGMENTS
                a = iz * @row + ix
                b = a + 1
                c = a + @row
                d = c + 1

                indices.push(a, c, b, b, c, d)

                ix += 1
            end

            iz += 1
        end

        indices
    end
end
