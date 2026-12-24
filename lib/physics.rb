require 'opal'
require 'js'
require 'native'

# Rapier physics world: terrain collider, static scenery and structures,
# a kinematic capsule that shoves debris, a character controller that stops
# the mecha at rocks, ruins and intact structures, and a camera ray cast.
# Fixed 60 Hz steps.
class Physics
    GRAVITY = -18
    STEP = 1.0 / 60
    MAX_STEPS = 3

    MECHA_RADIUS = 1.6
    MECHA_HALF_HEIGHT = 2.6

    # The movement capsule floats this high, so it slides past ground-level lips.
    MECHA_CLEARANCE = 0.5

    # Collision groups: membership in the high 16 bits, filter in the low 16.
    TERRAIN = 0x0001
    STATIC = 0x0002
    CHARACTER = 0x0008

    TERRAIN_GROUPS = (TERRAIN << 16) | 0xFFFF
    CHARACTER_GROUPS = CHARACTER << 16
    OBSTACLE_QUERY = (CHARACTER << 16) | STATIC

    # Feet can stand on obstacles up to this high above the ground.
    FOOTING_REACH = 2.5

    # Queries ignore moving things: debris (dynamic) and the pusher capsule (kinematic).
    EXCLUDE_MOVING = 2 | 4

    def initialize(terrain)
        @rapier = `window.RAPIER`

        @world = Native(`new #{@rapier}.World({ x: 0, y: #{GRAVITY}, z: 0 })`)

        @world.timestep = STEP

        @accumulator = 0

        create_terrain(terrain)
        create_mecha()
        create_controller()

        @static_body = fixed_body()
    end

    def step(dt)
        @accumulator = [ @accumulator + dt, STEP * MAX_STEPS ].min

        while @accumulator >= STEP
            @world.step()

            @accumulator -= STEP
        end
    end

    def move_mecha(x, y, z)
        @mecha.setNextKinematicTranslation({ x: x, y: y + MECHA_HALF_HEIGHT + MECHA_RADIUS, z: z }.to_n)
    end

    # Horizontal move from (x, y, z) by (dx, dz), slid along static obstacles. Returns [dx, dz].
    def resolve_mecha(x, y, z, dx, dz)
        @character.setTranslation({ x: x, y: y + MECHA_CLEARANCE + MECHA_HALF_HEIGHT + MECHA_RADIUS, z: z }.to_n)

        @controller.computeColliderMovement(@character, { x: dx, y: 0, z: dz }.to_n, EXCLUDE_MOVING, OBSTACLE_QUERY)

        movement = @controller.computedMovement()

        [ movement.x, movement.z ]
    end

    # Top of a static obstacle (rock, ruin, intact structure) under (x, z), if higher than the ground.
    def surface_height(x, z, ground)
        top = ground + FOOTING_REACH

        ray = Native(`new #{@rapier}.Ray({ x: #{x}, y: #{top}, z: #{z} }, { x: 0, y: -1, z: 0 })`)

        hit = @world.castRay(ray, FOOTING_REACH, true, EXCLUDE_MOVING, OBSTACLE_QUERY)

        hit ? [ top - hit.timeOfImpact, ground ].max : ground
    end

    # How far the camera can sit from `from` towards `to` before hitting a static obstacle.
    def clearance(from, to)
        dx = to[0] - from[0]
        dy = to[1] - from[1]
        dz = to[2] - from[2]

        length = Math.sqrt(dx * dx + dy * dy + dz * dz)

        return length if length < 0.001

        ray = Native(`new #{@rapier}.Ray({ x: #{from[0]}, y: #{from[1]}, z: #{from[2]} }, { x: #{dx / length}, y: #{dy / length}, z: #{dz / length} })`)

        hit = @world.castRay(ray, length, true, EXCLUDE_MOVING, OBSTACLE_QUERY)

        hit ? hit.timeOfImpact : length
    end

    # A fixed body holding the colliders of intact structures.
    def fixed_body()
        @world.createRigidBody(desc('RigidBodyDesc', 'fixed'))
    end

    def fixed_cuboid(body, half, position, quaternion)
        collider = desc('ColliderDesc', 'cuboid', half[0], half[1], half[2])
            .setTranslation(position[0], position[1], position[2])
            .setRotation(quaternion.to_n)

        @world.createCollider(collider, body)
    end

    def static_cuboid(half, position, quaternion)
        fixed_cuboid(@static_body, half, position, quaternion)
    end

    # Convex hull of points given in local space ([x, y, z, x, y, z, ...]).
    def static_hull(points, position, quaternion)
        hull = `#{@rapier}.ColliderDesc.convexHull(new Float32Array(#{points}))`

        return nil if `#{hull} == null`

        collider = Native(hull)
            .setTranslation(position[0], position[1], position[2])
            .setRotation(quaternion.to_n)

        @world.createCollider(collider, @static_body)
    end

    def remove_collider(collider)
        @world.removeCollider(collider, true)
    end

    # Rebuilds the terrain colliders of the given [tx, tz] tiles from the current mesh heights.
    def rebuild_terrain_tiles(terrain, tiles)
        tiles.each do |tx, tz|
            key = "#{tx}:#{tz}"

            remove_collider(@terrain_tiles[key]) if @terrain_tiles[key]

            build_tile(terrain, tx, tz)
        end
    end

    # A crater patch: ground for debris, like the terrain (outside obstacle queries).
    def ground_patch(positions, indices)
        terrain_trimesh(positions, indices)
    end

    def remove_body(body)
        @world.removeRigidBody(body)
    end

    # A dynamic convex hull from local points ([x, y, z, ...]); nil if the hull is degenerate.
    def dynamic_hull(points, position, quaternion)
        hull = `#{@rapier}.ColliderDesc.convexHull(new Float32Array(#{points}))`

        return nil if `#{hull} == null`

        body = @world.createRigidBody(dynamic_desc(position, quaternion))

        @world.createCollider(Native(hull).setDensity(2.6).setFriction(0.9).setRestitution(0.05), body)

        body
    end

    def dynamic_cuboid(half, position, quaternion)
        body = @world.createRigidBody(dynamic_desc(position, quaternion))

        collider = desc('ColliderDesc', 'cuboid', half[0], half[1], half[2])
            .setDensity(2.4)
            .setFriction(0.9)
            .setRestitution(0.05)

        @world.createCollider(collider, body)

        body
    end

    private

    def dynamic_desc(position, quaternion)
        desc('RigidBodyDesc', 'dynamic')
            .setTranslation(position[0], position[1], position[2])
            .setRotation(quaternion.to_n)
            .setLinearDamping(0.1)
            .setAngularDamping(0.4)
            .setCcdEnabled(true)
    end

    # Calls a static Rapier factory (e.g. ColliderDesc.cuboid). Done in raw JS because
    # Opal treats the classes, being plain functions, as Procs.
    def desc(klass, factory, *args)
        values = args.map(&:to_n)

        Native(`#{@rapier}[#{klass}][#{factory}].apply(#{@rapier}[#{klass}], #{values})`)
    end

    # The exact render triangles, so debris rests on the visible ground, split in tiles
    # so a crater only rebuilds a few. Outside the obstacle queries: height comes from the heightmap.
    def create_terrain(terrain)
        @terrain_body = fixed_body()
        @terrain_tiles = {}

        side = terrain.tiles_per_side

        side.times do |tz|
            side.times { |tx| build_tile(terrain, tx, tz) }
        end
    end

    def build_tile(terrain, tx, tz)
        positions, indices = terrain.tile_arrays(tx, tz)

        @terrain_tiles["#{tx}:#{tz}"] = terrain_trimesh(positions, indices)
    end

    def terrain_trimesh(positions, indices)
        shape = `#{@rapier}.ColliderDesc.trimesh(new Float32Array(#{positions}), new Uint32Array(#{indices}))`

        @world.createCollider(Native(shape).setFriction(1.0).setCollisionGroups(TERRAIN_GROUPS), @terrain_body)
    end

    def create_mecha()
        @mecha = @world.createRigidBody(desc('RigidBodyDesc', 'kinematicPositionBased'))

        @world.createCollider(desc('ColliderDesc', 'capsule', MECHA_HALF_HEIGHT, MECHA_RADIUS), @mecha)
    end

    # A separate, contact-free capsule used only for movement queries.
    def create_controller()
        @character = @world.createCollider(desc('ColliderDesc', 'capsule', MECHA_HALF_HEIGHT, MECHA_RADIUS).setCollisionGroups(CHARACTER_GROUPS))

        @controller = @world.createCharacterController(0.05)

        @controller.setUp({ x: 0, y: 1, z: 0 }.to_n)
        @controller.setSlideEnabled(true)
        @controller.disableAutostep()
        @controller.disableSnapToGround()
    end
end
