require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Blast craters: an analytic bowl, rim and lumpy mounds of thrown-out soil in
# the terrain height, drawn on a fine patch that replaces the coarse grid
# around it (overlapping patches merge), plus clods and rubble scattered on
# the mounds. The patch uses the terrain material, so no new shader compiles.
class Craters
    # Crater size relative to the blast radius, and its shape.
    RADIUS = 0.75
    DEPTH = 0.4
    RIM = 0.12
    EJECTA = 0.22

    CLODS = 2000
    CLOD_COLORS = [ [ 0.30, 0.25, 0.19 ], [ 0.22, 0.19, 0.15 ], [ 0.12, 0.11, 0.10 ] ]

    attr_reader :last

    def initialize(scene, terrain, physics)
        @scene = scene
        @terrain = terrain
        @physics = physics
        @material = terrain.materials[0]
        @random = SeededRandom.new(4711)
        @dummy = Three::Object3D.new()
        @color = Three::Color.new()

        @patches = []
    end

    # Clods use a rock shape and material (already compiled with instance colours).
    def attach(geometry, material)
        @clods = Three::InstancedMesh.new(geometry, material, CLODS)

        @clods.castShadow = true
        @clods.receiveShadow = true
        @clods.frustumCulled = false
        @clods.count = 0

        @clod_count = 0

        @scene.add(@clods)
    end

    def clear_last()
        @last = nil
    end

    def meshes
        @patches.map { |patch| patch[:mesh] }
    end

    def count
        @terrain.craters.length
    end

    # A crater under a blast; strength 0..1 scales it (1 = blast at ground level).
    # `last` keeps [x, z, radius] of the newest crater, for its flames and smoke.
    def add(x, z, blast_radius, strength)
        @last = nil

        radius = blast_radius * RADIUS * (0.6 + 0.4 * strength)
        reach = radius * Terrain::CRATER_REACH + @terrain.step + 1

        return unless @terrain.inside?(x, z, reach + @terrain.step)

        @terrain.add_crater(x, z, radius, radius * DEPTH * strength, radius * RIM * strength, radius * EJECTA * strength)

        bounds = @terrain.grid_bounds(x - reach, z - reach, x + reach, z + reach)

        @patches.select { |patch| overlap?(patch[:bounds], bounds) }.each do |patch|
            bounds = union(bounds, patch[:bounds])

            remove(patch)
        end

        @physics.rebuild_terrain_tiles(@terrain, @terrain.hide(bounds))

        build(bounds)
        scatter(x, z, radius, strength)

        @last = [ x, z, radius ]
    end

    private

    # Clods on the mounds: many small ones, a few big chunks near the rim, half buried.
    def scatter(x, z, radius, strength)
        return unless @clods

        count = (30 + 30 * strength).round

        count.times do
            break if @clod_count >= CLODS

            t = 1 + (Terrain::CRATER_REACH - 1) * @random.next_float() ** 2
            angle = @random.range(0, Math::PI * 2)

            px = x + Math.cos(angle) * t * radius
            pz = z + Math.sin(angle) * t * radius

            big = @random.next_float() < 0.12 && t < 1.4
            size = radius * (big ? @random.range(0.18, 0.3) : @random.range(0.03, 0.12))

            @dummy.position.set(px, @terrain.height_at(px, pz) - size * 0.25, pz)
            @dummy.rotation.set(@random.range(0, 6.3), @random.range(0, 6.3), @random.range(0, 6.3))
            @dummy.scale.set(size * @random.range(0.8, 1.3), size * @random.range(0.5, 0.9), size * @random.range(0.8, 1.3))
            @dummy.updateMatrix()

            @clods.setMatrixAt(@clod_count, @dummy.matrix)

            tone = CLOD_COLORS[(@random.next_float() * CLOD_COLORS.length).floor]
            burnt = t < 1.3 ? 0.6 : 1

            @color.setRGB(tone[0] * burnt, tone[1] * burnt, tone[2] * burnt, 'srgb')

            # The rock material is grey-brown; brighten so the instance colour reads as soil.
            @color.multiplyScalar(2.2)

            @clods.setColorAt(@clod_count, @color)

            @clod_count += 1
        end

        @clods.count = @clod_count
        @clods.instanceMatrix.needsUpdate = true
        @clods.instanceColor.needsUpdate = true if @clods.instanceColor
    end

    def build(bounds)
        positions, colors, indices = @terrain.patch_arrays(bounds)

        geometry = Three::BufferGeometry.new()

        geometry.setAttribute('position', Three::Float32BufferAttribute.new(positions, 3))
        geometry.setAttribute('color', Three::Float32BufferAttribute.new(colors, 3))
        geometry.setIndex(indices)
        geometry.computeVertexNormals()

        mesh = Three::Mesh.new(geometry, @material)

        mesh.receiveShadow = true
        mesh.castShadow = true

        @scene.add(mesh)

        @patches << { bounds: bounds, mesh: mesh, collider: @physics.ground_patch(positions, indices) }
    end

    def remove(patch)
        @scene.remove(patch[:mesh])

        patch[:mesh].geometry.dispose()

        @physics.remove_collider(patch[:collider])

        @patches.delete(patch)
    end

    def overlap?(a, b)
        a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3]
    end

    def union(a, b)
        [ [ a[0], b[0] ].min, [ a[1], b[1] ].min, [ a[2], b[2] ].max, [ a[3], b[3] ].max ]
    end
end
