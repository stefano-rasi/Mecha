require 'opal'

require 'lib/js/three'

# Blast craters: an analytic bowl in the terrain height, drawn on a fine patch
# that replaces the coarse grid around it (overlapping patches merge).
# The patch uses the terrain material, so no new shader is compiled.
class Craters
    # Crater size relative to the blast radius, and its shape.
    RADIUS = 0.75
    DEPTH = 0.4
    RIM = 0.12

    def initialize(scene, terrain, physics)
        @scene = scene
        @terrain = terrain
        @physics = physics
        @material = terrain.materials[0]

        @patches = []
    end

    def meshes
        @patches.map { |patch| patch[:mesh] }
    end

    def count
        @terrain.craters.length
    end

    # A crater under a blast; strength 0..1 scales it (1 = blast at ground level).
    def add(x, z, blast_radius, strength)
        radius = blast_radius * RADIUS * (0.6 + 0.4 * strength)
        reach = radius * 1.5 + @terrain.step + 1

        return unless @terrain.inside?(x, z, reach + @terrain.step)

        @terrain.add_crater(x, z, radius, radius * DEPTH * strength, radius * RIM * strength)

        bounds = @terrain.grid_bounds(x - reach, z - reach, x + reach, z + reach)

        @patches.select { |patch| overlap?(patch[:bounds], bounds) }.each do |patch|
            bounds = union(bounds, patch[:bounds])

            remove(patch)
        end

        @physics.rebuild_terrain_tiles(@terrain, @terrain.hide(bounds))

        build(bounds)
    end

    private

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
