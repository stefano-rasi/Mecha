require 'opal'
require 'js'
require 'native'

# Rapier physics world: terrain collider, a kinematic capsule for the mecha
# (it shoves debris), and helpers to create bodies. Fixed 60 Hz steps.
class Physics
    GRAVITY = -18
    STEP = 1.0 / 60
    MAX_STEPS = 3

    MECHA_RADIUS = 1.6
    MECHA_HALF_HEIGHT = 2.6

    def initialize(terrain)
        @rapier = `window.RAPIER`

        @world = Native(`new #{@rapier}.World({ x: 0, y: #{GRAVITY}, z: 0 })`)

        @world.timestep = STEP

        @accumulator = 0

        create_terrain(terrain)
        create_mecha()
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

    def remove_collider(collider)
        @world.removeCollider(collider, true)
    end

    def dynamic_cuboid(half, position, quaternion)
        body = @world.createRigidBody(
            desc('RigidBodyDesc', 'dynamic')
                .setTranslation(position[0], position[1], position[2])
                .setRotation(quaternion.to_n)
                .setLinearDamping(0.1)
                .setAngularDamping(0.4)
                .setCcdEnabled(true)
        )

        collider = desc('ColliderDesc', 'cuboid', half[0], half[1], half[2])
            .setDensity(2.4)
            .setFriction(0.9)
            .setRestitution(0.05)

        @world.createCollider(collider, body)

        body
    end

    private

    # Calls a static Rapier factory (e.g. ColliderDesc.cuboid). Done in raw JS because
    # Opal treats the classes, being plain functions, as Procs.
    def desc(klass, factory, *args)
        values = args.map(&:to_n)

        Native(`#{@rapier}[#{klass}][#{factory}].apply(#{@rapier}[#{klass}], #{values})`)
    end

    # The exact render triangles, so debris rests on the visible ground.
    def create_terrain(terrain)
        geometry = terrain.mesh.geometry

        vertices = geometry.attributes.position.array
        indices = geometry.index.array

        body = fixed_body()

        @world.createCollider(desc('ColliderDesc', 'trimesh', vertices, indices).setFriction(1.0), body)
    end

    def create_mecha()
        @mecha = @world.createRigidBody(desc('RigidBodyDesc', 'kinematicPositionBased'))

        @world.createCollider(desc('ColliderDesc', 'capsule', MECHA_HALF_HEIGHT, MECHA_RADIUS), @mecha)
    end
end
