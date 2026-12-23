require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Destructible structures made of pre-cut chunks (one instanced mesh for all).
# Intact chunks are fixed colliders; a blast turns nearby chunks into rigid
# bodies, and chunks that lose their support below collapse. Damage persists.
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

    attr_reader :materials, :mesh

    def initialize(scene, terrain, physics)
        @scene = scene
        @terrain = terrain
        @physics = physics
        @random = SeededRandom.new(2024)
        @dummy = Three::Object3D.new()
        @color = Three::Color.new()

        @chunks = []
        @active = []

        @material = Three::MeshStandardMaterial.new({ color: 'white', roughness: 0.85, metalness: 0 })

        @scorch_material = Three::MeshStandardMaterial.new({
            color: 'hsl(30, 15%, 6%)', roughness: 1, metalness: 0, vertexColors: true,
            transparent: true, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -4
        })

        @materials = [ @material, @scorch_material ]

        build()
    end

    def intact_count
        @chunks.length - @active.length
    end

    def debris_count
        @active.length
    end

    # Breaks everything within radius; returns the number of chunks set loose.
    def blast(center, radius)
        loosened = 0

        @chunks.each do |chunk|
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

        @mesh.instanceColor.needsUpdate = true

        scorch(center, radius * 0.9)

        loosened
    end

    # Copies moving bodies into the instanced mesh.
    def update()
        changed = false

        @active.each do |chunk|
            body = chunk[:body]

            next if body.isSleeping()

            position = body.translation()
            rotation = body.rotation()

            @dummy.position.set(position.x, position.y, position.z)
            @dummy.quaternion.set(rotation.x, rotation.y, rotation.z, rotation.w)
            @dummy.scale.set(chunk[:size][0], chunk[:size][1], chunk[:size][2])
            @dummy.updateMatrix()

            @mesh.setMatrixAt(chunk[:index], @dummy.matrix)

            changed = true
        end

        @mesh.instanceMatrix.needsUpdate = true if changed
    end

    private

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
            place(chunk)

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

    def footprint_base(cx, cz, width, depth)
        corners = [ [ -1, -1 ], [ 1, -1 ], [ -1, 1 ], [ 1, 1 ], [ 0, 0 ] ].map do |sx, sz|
            @terrain.height_at(cx + sx * width / 2, cz + sz * depth / 2)
        end

        corners.min - 0.3
    end

    def place(chunk)
        position = chunk[:position]
        quaternion = chunk[:quaternion]
        size = chunk[:size]

        @dummy.position.set(position[0], position[1], position[2])
        @dummy.quaternion.set(quaternion[:x], quaternion[:y], quaternion[:z], quaternion[:w])
        @dummy.scale.set(size[0], size[1], size[2])
        @dummy.updateMatrix()

        @mesh.setMatrixAt(chunk[:index], @dummy.matrix)
    end

    def distance_to(chunk, center)
        position = chunk[:body] ? chunk[:body].translation() : nil

        x, y, z = position ? [ position.x, position.y, position.z ] : chunk[:position]

        Math.sqrt((x - center[0]) ** 2 + (y - center[1]) ** 2 + (z - center[2]) ** 2)
    end

    def loosen(chunk, center, strength)
        @physics.remove_collider(chunk[:collider])

        chunk[:collider] = nil
        chunk[:body] = @physics.dynamic_cuboid(chunk[:half], chunk[:position], chunk[:quaternion])

        @active << chunk

        push(chunk, center, strength)
    end

    # Impulse away from the blast, biased upwards, plus a random spin.
    def push(chunk, center, strength)
        body = chunk[:body]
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

        @chunks.each { |chunk| intact[key(chunk[:structure], chunk[:cell])] = chunk unless chunk[:body] }

        loosened = 0

        @chunks.sort_by { |chunk| chunk[:cell][1] }.each do |chunk|
            next if chunk[:body] || chunk[:cell][1] == 0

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

    def darken(chunk, factor)
        @mesh.getColorAt(chunk[:index], @color)

        @color.multiplyScalar(factor) if factor < 1

        @mesh.setColorAt(chunk[:index], @color)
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
