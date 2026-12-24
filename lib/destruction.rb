require 'opal'

require 'lib/js/three'

require_relative 'noise'
require_relative 'craters'

# Destructible structures made of pre-cut chunks (one instanced mesh for all),
# plus the rocks and ruin slabs of the scenery, which shatter into fragments.
# Intact pieces are static colliders; a blast turns nearby pieces into rigid
# bodies, and structure chunks that lose their support below collapse.
# Damage persists: settled debris stays where it fell.
class Destruction
    CHUNK = 1.6

    # [ centre x, centre z, chunks across x, up, across z, hollow ]
    STRUCTURES = [
        [ -14, 62, 4, 10, 4, true ],
        [ 13, 74, 4, 12, 4, true ],
        [ 30, 52, 6, 5, 6, true ],
        [ -6, 38, 10, 4, 1, false ],
        [ 8, 44, 8, 3, 1, false ]
    ]

    SCORCH_SEGMENTS = 18

    # Fragment pools (instances are allocated up front: no hitch on the first blast).
    SLAB_FRAGMENTS = 2500
    ROCK_FRAGMENTS = 800

    # A slab breaks into at most this many pieces, none smaller than SLAB_PIECE.
    SLAB_PIECES = 60
    SLAB_PIECE = 1.4

    # Above this many moving bodies, the oldest settled ones are frozen in place.
    MAX_ACTIVE = 900

    attr_reader :materials, :mesh, :craters

    def initialize(scene, terrain, physics)
        @scene = scene
        @terrain = terrain
        @physics = physics
        @random = SeededRandom.new(2024)
        @dummy = Three::Object3D.new()
        @color = Three::Color.new()

        @chunks = []
        @active = []
        @frozen = 0
        @dirty_colors = []

        @material = Three::MeshStandardMaterial.new({ color: 'white', roughness: 0.85, metalness: 0 })

        @scorch_material = Three::MeshStandardMaterial.new({
            color: 'hsl(30, 15%, 6%)', roughness: 1, metalness: 0, vertexColors: true,
            transparent: true, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -4
        })

        @materials = [ @material, @scorch_material ]

        @craters = Craters.new(scene, terrain, physics)

        build()
    end

    # What a blast can be aimed at, besides terrain and scenery.
    def aim_meshes
        [ @mesh ] + @craters.meshes
    end

    # Rocks and ruin slabs become destructible; their fragments use the scenery materials.
    def attach(scenery)
        @scenery = scenery

        rock, concrete = scenery.materials

        @slab_pool = pool(Three::BoxGeometry.new(1, 1, 1), concrete, SLAB_FRAGMENTS)
        @rock_pool = pool(scenery.rock_geometries[0], rock, ROCK_FRAGMENTS)

        @craters.attach(scenery.rock_geometries[1], rock)
    end

    def intact_count
        @chunks.count { |chunk| !chunk[:loose] }
    end

    def debris_count
        @active.length + @frozen
    end

    # The newest crater as [x, z, radius] if the last blast dug one, else nil.
    def last_crater
        @craters.last
    end

    # Breaks everything within radius; returns the number of pieces set loose.
    def blast(center, radius)
        loosened = 0

        @chunks.each do |chunk|
            next if chunk[:frozen]

            distance = distance_to(chunk, center)

            next if distance > radius

            falloff = 1 - distance / radius

            if chunk[:body]
                push(chunk, center, falloff * 0.6)
            else
                loosen(chunk, center, falloff)

                loosened += 1
            end

            darken(chunk, 0.35 + 0.5 * (1 - falloff))
        end

        loosened += collapse() if loosened > 0
        loosened += shatter_scenery(center, radius) if @scenery

        @dirty_colors.uniq.each { |mesh| mesh.instanceColor.needsUpdate = true }
        @dirty_colors = []

        mark_ground(center, radius)

        loosened
    end

    # Copies moving bodies into their instanced meshes; freezes the oldest settled
    # bodies when there are too many.
    def update()
        changed = []

        @active.each do |piece|
            body = piece[:body]

            next if body.isSleeping()

            position = body.translation()
            rotation = body.rotation()

            @dummy.position.set(position.x, position.y, position.z)
            @dummy.quaternion.set(rotation.x, rotation.y, rotation.z, rotation.w)
            @dummy.scale.set(piece[:size][0], piece[:size][1], piece[:size][2])
            @dummy.updateMatrix()

            piece[:mesh].setMatrixAt(piece[:index], @dummy.matrix)

            changed << piece[:mesh]
        end

        changed.uniq.each { |mesh| mesh.instanceMatrix.needsUpdate = true }

        freeze_oldest() if @active.length > MAX_ACTIVE
    end

    private

    # Near the ground a blast digs a crater (scorched on its patch); higher up it only scorches.
    def mark_ground(center, radius)
        height = center[1] - @terrain.height_at(center[0], center[2])
        strength = (1 - height / (radius * 1.5)).clamp(0, 1)

        if strength > 0.25
            @craters.add(center[0], center[2], radius, strength)
        else
            @craters.clear_last()

            scorch(center, radius * 0.9)
        end
    end

    def build()
        STRUCTURES.each_with_index do |(cx, cz, nx, ny, nz, hollow), structure|
            base = footprint_base(cx, cz, nx * CHUNK, nz * CHUNK)
            fixed = @physics.fixed_body()

            ny.times do |j|
                nx.times do |i|
                    nz.times do |k|
                        edge = i == 0 || k == 0 || i == nx - 1 || k == nz - 1

                        next if hollow && !edge

                        add_chunk(structure, fixed, [ i, j, k ], [
                            cx + (i - (nx - 1) / 2.0) * CHUNK,
                            base + (j + 0.5) * CHUNK,
                            cz + (k - (nz - 1) / 2.0) * CHUNK
                        ])
                    end
                end
            end
        end

        @mesh = Three::InstancedMesh.new(Three::BoxGeometry.new(1, 1, 1), @material, @chunks.length)

        @mesh.castShadow = true
        @mesh.receiveShadow = true

        @chunks.each do |chunk|
            chunk[:mesh] = @mesh

            place(@mesh, chunk[:index], chunk[:position], chunk[:quaternion], chunk[:size])

            shade = @random.range(0.36, 0.46)

            @color.setRGB(shade, shade * 0.97, shade * 0.92, 'srgb')

            @mesh.setColorAt(chunk[:index], @color)
        end

        @mesh.instanceMatrix.needsUpdate = true
        @mesh.instanceColor.needsUpdate = true
        @mesh.computeBoundingSphere()

        @scene.add(@mesh)
    end

    # Slightly uneven chunks and small gaps, so the cuts read as pre-fractured.
    def add_chunk(structure, fixed, cell, position)
        size = [ CHUNK * @random.range(0.93, 0.99), CHUNK * @random.range(0.93, 0.99), CHUNK * @random.range(0.93, 0.99) ]

        yaw = @random.range(-0.03, 0.03)
        quaternion = { x: 0, y: Math.sin(yaw / 2), z: 0, w: Math.cos(yaw / 2) }

        half = size.map { |value| value / 2 }

        chunk = {
            index: @chunks.length, structure: structure, cell: cell, position: position,
            quaternion: quaternion, size: size, half: half, body: nil
        }

        chunk[:collider] = @physics.fixed_cuboid(fixed, half, position, quaternion)

        @chunks << chunk
    end

    # An instanced mesh with room for `capacity` fragments, drawing only those in use.
    # One hidden instance is drawn from the start so its shaders compile at load time.
    def pool(geometry, material, capacity)
        mesh = Three::InstancedMesh.new(geometry, material, capacity)

        mesh.castShadow = true
        mesh.receiveShadow = true
        mesh.frustumCulled = false

        place(mesh, 0, [ 0, -1000, 0 ], { x: 0, y: 0, z: 0, w: 1 }, [ 0.001, 0.001, 0.001 ])

        @color.setRGB(1, 1, 1)

        mesh.setColorAt(0, @color)
        mesh.count = 1

        @scene.add(mesh)

        { mesh: mesh, used: 1, capacity: capacity }
    end

    def allocate(pool)
        return nil if pool[:used] >= pool[:capacity]

        index = pool[:used]

        pool[:used] += 1
        pool[:mesh].count = pool[:used]

        index
    end

    def footprint_base(cx, cz, width, depth)
        corners = [ [ -1, -1 ], [ 1, -1 ], [ -1, 1 ], [ 1, 1 ], [ 0, 0 ] ].map do |sx, sz|
            @terrain.height_at(cx + sx * width / 2, cz + sz * depth / 2)
        end

        corners.min - 0.3
    end

    def place(mesh, index, position, quaternion, size)
        @dummy.position.set(position[0], position[1], position[2])
        @dummy.quaternion.set(quaternion[:x], quaternion[:y], quaternion[:z], quaternion[:w])
        @dummy.scale.set(size[0], size[1], size[2])
        @dummy.updateMatrix()

        mesh.setMatrixAt(index, @dummy.matrix)
    end

    def distance_to(chunk, center)
        position = chunk[:body] ? chunk[:body].translation() : nil

        x, y, z = position ? [ position.x, position.y, position.z ] : chunk[:position]

        Math.sqrt((x - center[0]) ** 2 + (y - center[1]) ** 2 + (z - center[2]) ** 2)
    end

    def loosen(chunk, center, strength)
        @physics.remove_collider(chunk[:collider])

        chunk[:collider] = nil
        chunk[:loose] = true
        chunk[:body] = @physics.dynamic_cuboid(chunk[:half], chunk[:position], chunk[:quaternion])

        @active << chunk

        push(chunk, center, strength)
    end

    # Impulse away from the blast, biased upwards, plus a random spin.
    def push(piece, center, strength)
        body = piece[:body]
        position = body.translation()

        dx = position.x - center[0]
        dy = position.y - center[1]
        dz = position.z - center[2]

        length = [ Math.sqrt(dx * dx + dy * dy + dz * dz), 0.001 ].max
        mass = body.mass()
        speed = 26 * strength

        body.applyImpulse({ x: dx / length * speed * mass, y: (dy / length + 0.6) * speed * mass, z: dz / length * speed * mass }.to_n, true)

        spin = mass * 3 * strength

        body.applyTorqueImpulse({ x: @random.range(-spin, spin), y: @random.range(-spin, spin), z: @random.range(-spin, spin) }.to_n, true)
    end

    # Any intact chunk whose cell below is gone (or loose) falls too, bottom to top.
    def collapse()
        intact = {}

        @chunks.each { |chunk| intact[key(chunk[:structure], chunk[:cell])] = chunk unless chunk[:loose] }

        loosened = 0

        @chunks.sort_by { |chunk| chunk[:cell][1] }.each do |chunk|
            next if chunk[:loose] || chunk[:cell][1] == 0

            i, j, k = chunk[:cell]

            next if intact[key(chunk[:structure], [ i, j - 1, k ])]

            intact.delete(key(chunk[:structure], chunk[:cell]))

            loosen(chunk, chunk[:position], 0.04)

            loosened += 1
        end

        loosened
    end

    def key(structure, cell)
        "#{structure}:#{cell[0]}:#{cell[1]}:#{cell[2]}"
    end

    def darken(piece, factor)
        mesh = piece[:mesh]

        mesh.getColorAt(piece[:index], @color)

        @color.multiplyScalar(factor) if factor < 1

        mesh.setColorAt(piece[:index], @color)

        @dirty_colors << mesh
    end

    # Rocks and slabs reached by the blast shatter completely.
    def shatter_scenery(center, radius)
        loosened = 0

        @scenery.records.each do |record|
            next if record[:destroyed]

            position = record[:position]
            reach = record[:scale].max * 0.5

            distance = Math.sqrt((position[0] - center[0]) ** 2 + (position[1] - center[1]) ** 2 + (position[2] - center[2]) ** 2)

            next if distance - reach > radius

            @physics.remove_collider(record[:collider]) if record[:collider]

            record[:collider] = nil

            @scenery.remove(record)

            loosened += record[:kind] == :rock ? shatter_rock(record, center, radius) : shatter_slab(record, center, radius)
        end

        loosened
    end

    # A grid of concrete pieces filling the slab; pieces far from the blast just drop.
    def shatter_slab(record, center, radius)
        size = record[:scale]

        piece = [ SLAB_PIECE, ((size[0] * size[1] * size[2]) / SLAB_PIECES) ** (1.0 / 3) ].max

        counts = size.map { |extent| [ (extent / piece).round, 1 ].max }
        cell = [ size[0] / counts[0], size[1] / counts[1], size[2] / counts[2] ]

        loosened = 0

        counts[0].times do |i|
            counts[1].times do |j|
                counts[2].times do |k|
                    local = [ (i + 0.5) * cell[0] - size[0] / 2, (j + 0.5) * cell[1] - size[1] / 2, (k + 0.5) * cell[2] - size[2] / 2 ]
                    extent = cell.map { |value| value * @random.range(0.9, 0.98) }

                    loosened += 1 if spawn_fragment(@slab_pool, record, local, record[:quaternion], extent, center, radius, @random.range(0.32, 0.42))
                end
            end
        end

        loosened
    end

    # 5-8 smaller rocks in random orientations from inside the original.
    def shatter_rock(record, center, radius)
        scale = record[:scale]

        count = (5 + @random.range(0, 4)).floor
        loosened = 0

        count.times do
            local = scale.map { |value| value * @random.range(-0.22, 0.22) }
            extent = scale.map { |value| value * @random.range(0.3, 0.5) }

            loosened += 1 if spawn_fragment(@rock_pool, record, local, random_quaternion(), extent, center, radius, @random.range(0.8, 1.0), true)
        end

        loosened
    end

    # One dynamic fragment at a point given in the record's local frame.
    def spawn_fragment(pool, record, local, quaternion, extent, center, radius, shade, rock = false)
        index = allocate(pool)

        return false unless index

        offset = rotate(record[:quaternion], local)
        position = record[:position]
        world = [ position[0] + offset[0], position[1] + offset[1], position[2] + offset[2] ]

        body = if rock
            points = @scenery.rock_points[0]

            @physics.dynamic_hull((0...points.length).map { |j| points[j] * extent[j % 3] }, world, quaternion)
        else
            @physics.dynamic_cuboid(extent.map { |value| value / 2 }, world, quaternion)
        end

        return false unless body

        fragment = { mesh: pool[:mesh], index: index, size: extent, body: body }

        place(pool[:mesh], index, world, quaternion, extent)

        distance = Math.sqrt((world[0] - center[0]) ** 2 + (world[1] - center[1]) ** 2 + (world[2] - center[2]) ** 2)
        falloff = [ 1 - distance / radius, 0 ].max

        @color.setRGB(shade, shade * 0.97, shade * 0.93, 'srgb')
        @color.multiplyScalar(0.45 + 0.55 * (1 - falloff))

        pool[:mesh].setColorAt(index, @color)

        @dirty_colors << pool[:mesh]

        pool[:mesh].instanceMatrix.needsUpdate = true

        @active << fragment

        push(fragment, center, [ falloff, 0.05 ].max)

        true
    end

    # Settled bodies stop simulating; their instance keeps the final pose.
    def freeze_oldest()
        excess = @active.length - MAX_ACTIVE
        kept = []

        @active.each do |piece|
            if excess > 0 && piece[:body].isSleeping()
                @physics.remove_body(piece[:body])

                piece[:body] = nil
                piece[:frozen] = true

                @frozen += 1
                excess -= 1
            else
                kept << piece
            end
        end

        @active = kept
    end

    def rotate(q, v)
        # v' = v + 2w (q × v) + 2 q × (q × v)
        cx = q[:y] * v[2] - q[:z] * v[1]
        cy = q[:z] * v[0] - q[:x] * v[2]
        cz = q[:x] * v[1] - q[:y] * v[0]

        dx = q[:y] * cz - q[:z] * cy
        dy = q[:z] * cx - q[:x] * cz
        dz = q[:x] * cy - q[:y] * cx

        [ v[0] + 2 * (q[:w] * cx + dx), v[1] + 2 * (q[:w] * cy + dy), v[2] + 2 * (q[:w] * cz + dz) ]
    end

    def random_quaternion()
        angle = @random.range(0, Math::PI * 2)
        y = @random.range(-1, 1)
        flat = Math.sqrt(1 - y * y)
        turn = @random.range(0, Math::PI * 2)

        axis = [ Math.cos(angle) * flat, y, Math.sin(angle) * flat ]
        s = Math.sin(turn / 2)

        { x: axis[0] * s, y: axis[1] * s, z: axis[2] * s, w: Math.cos(turn / 2) }
    end

    # A dark disc that follows the ground, with a soft ragged edge.
    def scorch(center, radius)
        positions = []
        colors = []
        indices = []

        rings = SCORCH_SEGMENTS / 2
        noise_offset = @random.range(0, 100)

        (rings + 1).times do |ring|
            SCORCH_SEGMENTS.times do |segment|
                angle = segment * Math::PI * 2 / SCORCH_SEGMENTS
                edge = 0.75 + 0.35 * Noise.value(Math.cos(angle) * 2 + noise_offset, Math.sin(angle) * 2)
                distance = radius * edge * ring / rings

                x = center[0] + Math.cos(angle) * distance
                z = center[2] + Math.sin(angle) * distance

                positions.push(x, @terrain.height_at(x, z) + 0.08, z)
                colors.push(1, 1, 1, 0.9 * (1 - (ring.to_f / rings) ** 2))

                next if ring == 0

                a = (ring - 1) * SCORCH_SEGMENTS + segment
                b = (ring - 1) * SCORCH_SEGMENTS + (segment + 1) % SCORCH_SEGMENTS
                c = ring * SCORCH_SEGMENTS + segment
                d = ring * SCORCH_SEGMENTS + (segment + 1) % SCORCH_SEGMENTS

                indices.push(a, b, c, b, d, c)
            end
        end

        geometry = Three::BufferGeometry.new()

        geometry.setAttribute('position', Three::Float32BufferAttribute.new(positions, 3))
        geometry.setAttribute('color', Three::Float32BufferAttribute.new(colors, 4))
        geometry.setIndex(indices)
        geometry.computeVertexNormals()

        decal = Three::Mesh.new(geometry, @scorch_material)

        decal.receiveShadow = true

        @scene.add(decal)
    end
end
