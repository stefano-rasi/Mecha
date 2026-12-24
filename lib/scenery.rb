require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Rocks, ruined concrete slabs and distant megastructure pylons.
# Placeholder shapes that give the lighting something to work on.
# Rocks and ruin slabs are listed in `records`, so Destruction can shatter them.
class Scenery
    ROCK_CLUSTERS = 45
    RUIN_SITES = 9
    PYLONS = 7

    # Rocks smaller than this get no collider: the mecha steps over them.
    MIN_SOLID_ROCK = 2.0

    attr_reader :meshes, :materials, :records, :rock_geometries, :rock_points

    def initialize(terrain)
        @terrain = terrain
        @random = SeededRandom.new(1337)
        @dummy = Three::Object3D.new()
        @meshes = []
        @colliders = []
        @records = []

        rock = Three::MeshStandardMaterial.new({ color: 'hsl(25, 8%, 33%)', roughness: 0.92, metalness: 0, flatShading: true })
        concrete = Three::MeshStandardMaterial.new({ color: 'hsl(35, 6%, 40%)', roughness: 0.85, metalness: 0 })

        @materials = [ rock, concrete ]

        build_rocks(rock)
        build_ruins(concrete)
        build_pylons(concrete)
    end

    # Static colliders matching the placed shapes (call once, after physics exists).
    # Each destructible record keeps its collider, so it can be removed later.
    def add_colliders(physics)
        @records.each do |record|
            record[:collider] = add_collider(physics, record[:collider_spec]) if record[:collider_spec]
        end

        @colliders.each { |spec| add_collider(physics, spec) }
    end

    # Hides a shattered rock or slab (its instance shrinks to nothing).
    def remove(record)
        @dummy.position.set(0, -1000, 0)
        @dummy.scale.set(0, 0, 0)
        @dummy.updateMatrix()

        record[:mesh].setMatrixAt(record[:index], @dummy.matrix)
        record[:mesh].instanceMatrix.needsUpdate = true

        record[:destroyed] = true
    end

    private

    def add_collider(physics, spec)
        if spec[:hull]
            physics.static_hull(spec[:hull], spec[:position], spec[:quaternion])
        else
            physics.static_cuboid(spec[:half], spec[:position], spec[:quaternion])
        end
    end

    def build_rocks(material)
        placements = []

        # One cluster in front of the starting camera, the rest scattered.
        centers = [ [ -30, 55 ] ]

        ROCK_CLUSTERS.times do
            angle = @random.range(0, Math::PI * 2)
            distance = @random.range(25, 650)

            centers << [ Math.cos(angle) * distance, Math.sin(angle) * distance ]
        end

        centers.each do |cx, cz|
            @random.range(3, 9).floor.times do
                size = @random.next_float() ** 3 * 9 + 0.8

                placements << [ cx + @random.range(-14, 14), cz + @random.range(-14, 14), size ]
            end
        end

        geometries = [ rock_geometry(1.0), rock_geometry(2.3) ]

        @rock_geometries = geometries
        @rock_points = geometries.map { |geometry| local_points(geometry) }

        geometries.each_with_index do |geometry, index|
            mine = []

            placements.each_with_index do |placement, i|
                mine << placement if i % geometries.length == index
            end

            mesh = instanced(geometry, material, mine.length, true)
            points = @rock_points[index]

            mine.each_with_index do |(x, z, size), i|
                y = @terrain.height_at(x, z) - size * 0.25
                scale = [ size * @random.range(0.8, 1.4), size * @random.range(0.6, 1.0), size * @random.range(0.8, 1.4) ]

                quaternion = place(mesh, i, [ x, y, z ], [ @random.range(0, 6.3), @random.range(0, 6.3), @random.range(0, 6.3) ], scale)

                spec = nil

                if size >= MIN_SOLID_ROCK
                    spec = { hull: (0...points.length).map { |j| points[j] * scale[j % 3] }, position: [ x, y, z ], quaternion: quaternion }
                end

                @records << {
                    kind: :rock, mesh: mesh, index: i, geometry: index,
                    position: [ x, y, z ], quaternion: quaternion, scale: scale, collider_spec: spec
                }
            end

            finish(mesh)
        end
    end

    def rock_geometry(seed)
        geometry = Three::IcosahedronGeometry.new(1, 1)

        position = geometry.attributes.position

        position.count.times do |i|
            x = position.getX(i)
            y = position.getY(i)
            z = position.getZ(i)

            # Same position gives the same offset, so shared corners stay closed.
            value = Math.sin(x * 12.9898 * seed + y * 78.233 + z * 37.719 * seed) * 43758.5453
            scale = 0.75 + 0.5 * (value - value.floor)

            position.setXYZ(i, x * scale, y * scale * 0.75, z * scale)
        end

        geometry.computeVertexNormals()

        geometry
    end

    def build_ruins(material)
        slabs = []

        # One site ahead of the starting camera, the rest scattered.
        sites = [ [ 15, 95 ] ]

        RUIN_SITES.times do
            angle = @random.range(0, Math::PI * 2)
            distance = @random.range(90, 520)

            sites << [ Math.cos(angle) * distance, Math.sin(angle) * distance ]
        end

        sites.each do |sx, sz|
            @random.range(4, 8).floor.times do
                slabs << [
                    sx + @random.range(-25, 25), sz + @random.range(-25, 25),
                    @random.range(3, 12), @random.range(8, 32), @random.range(1.2, 2.6)
                ]
            end
        end

        mesh = instanced(Three::BoxGeometry.new(1, 1, 1), material, slabs.length, true)

        slabs.each_with_index do |(x, z, width, height, depth), i|
            y = @terrain.height_at(x, z) + height * 0.35

            quaternion = place(mesh, i, [ x, y, z ], [ @random.range(-0.3, 0.3), @random.range(0, 6.3), @random.range(-0.3, 0.3) ],
                [ width, height, depth ])

            @records << {
                kind: :ruin, mesh: mesh, index: i,
                position: [ x, y, z ], quaternion: quaternion, scale: [ width, height, depth ],
                collider_spec: { half: [ width / 2, height / 2, depth / 2 ], position: [ x, y, z ], quaternion: quaternion }
            }
        end

        finish(mesh)
    end

    def build_pylons(material)
        mesh = instanced(Three::BoxGeometry.new(1, 1, 1), material, PYLONS, false)

        PYLONS.times do |i|
            angle = i * Math::PI * 2 / PYLONS + @random.range(-0.3, 0.3)
            distance = @random.range(750, 1000)

            x = Math.cos(angle) * distance
            z = Math.sin(angle) * distance

            height = @random.range(180, 300)
            width = @random.range(16, 26)
            depth = @random.range(16, 26)
            position = [ x, @terrain.height_at(x, z) + height / 2 - 20, z ]

            quaternion = place(mesh, i, position, [ 0, @random.range(0, 6.3), 0 ], [ width, height, depth ])

            @colliders << { half: [ width / 2, height / 2, depth / 2 ], position: position, quaternion: quaternion }
        end

        finish(mesh)
    end

    def instanced(geometry, material, count, shadows)
        mesh = Three::InstancedMesh.new(geometry, material, count)

        mesh.castShadow = shadows
        mesh.receiveShadow = true

        @meshes << mesh

        mesh
    end

    # Returns the rotation as a quaternion hash, for the matching collider.
    def place(mesh, index, position, rotation, scale)
        @dummy.position.set(position[0], position[1], position[2])
        @dummy.rotation.set(rotation[0], rotation[1], rotation[2])
        @dummy.scale.set(scale[0], scale[1], scale[2])
        @dummy.updateMatrix()

        mesh.setMatrixAt(index, @dummy.matrix)

        quaternion = @dummy.quaternion

        { x: quaternion.x, y: quaternion.y, z: quaternion.z, w: quaternion.w }
    end

    def local_points(geometry)
        position = geometry.attributes.position

        points = []

        position.count.times { |i| points.push(position.getX(i), position.getY(i), position.getZ(i)) }

        points
    end

    def finish(mesh)
        mesh.instanceMatrix.needsUpdate = true

        mesh.computeBoundingSphere()
    end
end
