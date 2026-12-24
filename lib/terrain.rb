require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Heightmap terrain: a flat-ish plain around the spawn, rolling hills,
# and a ring of ridged mountains in the distance. Craters are analytic bowls
# added to the height; Craters draws them on fine patches, and the coarse grid
# under a patch is pushed out of sight.
class Terrain
    SIZE = 2000
    SEGMENTS = 320

    # Physics colliders are built per tile of TILE x TILE cells.
    TILE = 16

    # Patch cells per terrain cell (0.625 m), and how far hidden grid vertices drop.
    PATCH_DIVISIONS = 10
    HIDDEN_DEPTH = 30

    SCORCH = [ 0.025, 0.022, 0.02 ]
    EJECTA = [ 0.30, 0.25, 0.19 ]

    # Thrown-out soil reaches this many crater radii from the centre.
    CRATER_REACH = 2.2

    GRASS = [ 0.34, 0.35, 0.24 ]
    DIRT = [ 0.40, 0.35, 0.28 ]
    ROCK = [ 0.44, 0.43, 0.41 ]
    SNOW = [ 0.86, 0.87, 0.90 ]

    attr_reader :mesh, :materials, :step, :craters

    def initialize()
        @step = SIZE / SEGMENTS
        @half = SIZE / 2
        @row = SEGMENTS + 1
        @heights = []
        @craters = []

        build()
    end

    # Height of the ground at (x, z), craters included.
    def height_at(x, z)
        base_height_at(x, z) + crater_offset(x, z)
    end

    # The original surface, interpolated on the same triangles as the mesh.
    def base_height_at(x, z)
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

    def crater_offset(x, z)
        offset = 0

        @craters.each do |crater|
            dx = x - crater[:x]
            dz = z - crater[:z]

            t = Math.hypot(dx, dz) / crater[:radius]

            next if t >= CRATER_REACH

            offset += if t < 1
                -crater[:depth] * (1 - t * t) + crater[:rim] * t ** 4
            else
                crater[:rim] * (1 - Noise.smoothstep(1, 1.5, t))
            end

            offset += ejecta(crater, dx, dz, t)
        end

        offset
    end

    # A bowl of the given radius and depth, a raised rim out to 1.5 radius, and
    # lumpy mounds of thrown-out soil (ejecta) out to CRATER_REACH radii.
    def add_crater(x, z, radius, depth, rim, ejecta)
        @craters << { x: x, z: z, radius: radius, depth: depth, rim: rim, ejecta: ejecta, seed: @craters.length * 17.3 }
    end

    def inside?(x, z, margin)
        x.abs < @half - margin && z.abs < @half - margin
    end

    # Grid-aligned cell bounds [ix0, iz0, ix1, iz1] covering the rectangle.
    def grid_bounds(x0, z0, x1, z1)
        [
            ((x0 + @half) / @step).floor.clamp(0, SEGMENTS), ((z0 + @half) / @step).floor.clamp(0, SEGMENTS),
            ((x1 + @half) / @step).ceil.clamp(0, SEGMENTS), ((z1 + @half) / @step).ceil.clamp(0, SEGMENTS)
        ]
    end

    # Drops the grid vertices strictly inside the bounds out of sight (a patch covers them).
    # Returns the tiles whose colliders must be rebuilt, as [tx, tz] pairs.
    def hide(bounds)
        ix0, iz0, ix1, iz1 = bounds

        tiles = {}

        ((iz0 + 1)...iz1).each do |iz|
            ((ix0 + 1)...ix1).each do |ix|
                index = iz * @row + ix

                @mesh_heights[index] = @heights[index] - HIDDEN_DEPTH

                @position.setY(index, @mesh_heights[index])

                tile_keys(ix, iz).each { |key| tiles[key] = true }
            end
        end

        @position.needsUpdate = true

        tiles.keys.map { |key| key.split(':').map(&:to_i) }
    end

    def tiles_per_side
        SEGMENTS / TILE
    end

    # Collider triangles of one tile, from the (possibly hidden) mesh heights.
    def tile_arrays(tx, tz)
        positions = []
        indices = []

        (0..TILE).each do |j|
            (0..TILE).each do |i|
                ix = tx * TILE + i
                iz = tz * TILE + j

                positions.push(ix * @step - @half, @mesh_heights[iz * @row + ix], iz * @step - @half)
            end
        end

        side = TILE + 1

        TILE.times do |j|
            TILE.times do |i|
                a = j * side + i
                b = a + 1
                c = a + side
                d = c + 1

                indices.push(a, c, b, b, c, d)
            end
        end

        [ positions, indices ]
    end

    # Fine patch over the bounds: positions, colours (scorched near craters) and indices.
    # Its border runs along grid lines, so it meets the coarse mesh without gaps.
    def patch_arrays(bounds)
        ix0, iz0, ix1, iz1 = bounds

        columns = (ix1 - ix0) * PATCH_DIVISIONS
        rows = (iz1 - iz0) * PATCH_DIVISIONS
        spacing = @step / PATCH_DIVISIONS

        x0 = ix0 * @step - @half
        z0 = iz0 * @step - @half

        positions = []
        colors = []
        indices = []

        (0..rows).each do |j|
            (0..columns).each do |i|
                x = x0 + i * spacing
                z = z0 + j * spacing

                height = height_at(x, z)

                dx = (height_at(x + spacing, z) - height_at(x - spacing, z)) / (2 * spacing)
                dz = (height_at(x, z + spacing) - height_at(x, z - spacing)) / (2 * spacing)

                slope = 1 - 1 / Math.sqrt(1 + dx * dx + dz * dz)

                color = scorched(x, z, ground_color(x, z, height, slope))

                positions.push(x, height, z)
                colors.push(color[0], color[1], color[2])
            end
        end

        side = columns + 1

        rows.times do |j|
            columns.times do |i|
                a = j * side + i
                b = a + 1
                c = a + side
                d = c + 1

                indices.push(a, c, b, b, c, d)
            end
        end

        [ positions, colors, indices ]
    end

    private

    # Uneven ring: thick lobes in some directions, plus small lumps.
    def ejecta(crater, dx, dz, t)
        ring = Noise.smoothstep(0.85, 1.15, t) * (1 - Noise.smoothstep(1.25, CRATER_REACH, t))

        return 0 if ring <= 0

        angle = Math.atan2(dz, dx)
        seed = crater[:seed]

        lobes = 0.55 + 0.45 * Noise.value(Math.cos(angle) * 2.2 + seed, Math.sin(angle) * 2.2 - seed)
        lumps = 0.75 + 0.25 * Noise.value((crater[:x] + dx) * 0.6, (crater[:z] + dz) * 0.6)

        crater[:ejecta] * ring * lobes * lumps
    end

    def tile_keys(ix, iz)
        xs = [ (ix / TILE).floor ]
        zs = [ (iz / TILE).floor ]

        xs << xs[0] - 1 if ix % TILE == 0
        zs << zs[0] - 1 if iz % TILE == 0

        keys = []

        xs.each do |tx|
            zs.each do |tz|
                keys << "#{tx}:#{tz}" if tx >= 0 && tz >= 0 && tx < tiles_per_side && tz < tiles_per_side
            end
        end

        keys
    end

    # Bare dirt inside a crater, burnt black towards the centre, with a ragged edge.
    def scorched(x, z, color)
        burn = 0
        dirt = 0

        @craters.each do |crater|
            distance = Math.hypot(x - crater[:x], z - crater[:z])
            radius = crater[:radius]
            ragged = 1.15 + 0.3 * Noise.value(x * 0.35, z * 0.35)

            spread = radius * (1.75 + 0.35 * Noise.value(x * 0.15 + 9, z * 0.15))

            dirt = [ dirt, 1 - Noise.smoothstep(radius * 1.1, spread, distance) ].max
            burn = [ burn, 1 - Noise.smoothstep(radius * 0.25, radius * ragged, distance) ].max
        end

        return color if dirt <= 0

        soil = EJECTA.map { |channel| channel ** 2.2 }

        color = Noise.mix(color, soil, 0.8 * dirt)

        Noise.mix(color, SCORCH, 0.85 * burn)
    end

    def build()
        sample_heights()

        geometry = Three::BufferGeometry.new()

        positions, colors = vertices()

        geometry.setAttribute('position', Three::Float32BufferAttribute.new(positions, 3))
        geometry.setAttribute('color', Three::Float32BufferAttribute.new(colors, 3))
        geometry.setIndex(indices())
        geometry.computeVertexNormals()

        @position = geometry.attributes.position
        @mesh_heights = @heights.dup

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
