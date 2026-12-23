require 'opal'

require 'lib/js/three'

class Mecha
    STRIDE = 0.55

    EYE = Three::MeshStandardMaterial.new({ color: 'black', emissive: 'hsl(190, 100%, 60%)', emissiveIntensity: 2 })
    TRIM = Three::MeshStandardMaterial.new({ color: 'hsl(45, 80%, 50%)', roughness: 0.3, metalness: 0.8 })
    ARMOR = Three::MeshStandardMaterial.new({ color: 'hsl(40, 30%, 92%)', roughness: 0.4, metalness: 0.2 })
    FRAME = Three::MeshStandardMaterial.new({ color: 'hsl(220, 10%, 22%)', roughness: 0.7, metalness: 0.5 })

    MATERIALS = [ EYE, TRIM, ARMOR, FRAME ]

    RUN_SPEED = 14
    WALK_SPEED = 6
    TURN_SPEED = 1.8

    attr_reader :root

    def initialize()
        @root = Three::Group.new()

        @phase = 0
        @gait = 0

        build()
    end

    def position
        @root.position
    end

    def yaw
        @root.rotation.y
    end

    def update(dt, forward, turn, run)
        speed = run ? RUN_SPEED : WALK_SPEED

        @root.rotation.y += turn * TURN_SPEED * dt

        distance = forward * speed * dt

        @root.position.x += Math.sin(yaw) * distance
        @root.position.z += Math.cos(yaw) * distance

        animate(dt, forward, turn, run)
    end

    private

    def animate(dt, forward, turn, run)
        moving = forward != 0 || turn != 0

        target = moving ? (run ? 1.4 : 1) : 0

        @gait += (target - @gait) * [dt * 6, 1].min

        direction = forward < 0 ? -1 : 1

        @phase += dt * (run ? 7 : 4.5) * direction if moving

        swing = Math.sin(@phase) * STRIDE * @gait

        @hips[0].rotation.x = swing
        @hips[1].rotation.x = -swing

        @knees[0].rotation.x = [Math.cos(@phase), 0].max * 0.9 * @gait
        @knees[1].rotation.x = [-Math.cos(@phase), 0].max * 0.9 * @gait

        @shoulders[0].rotation.x = -swing * 0.6
        @shoulders[1].rotation.x = swing * 0.6 - 0.3

        @body.position.y = Math.cos(@phase).abs * 0.18 * @gait
        @body.rotation.x = 0.12 * @gait * direction
        @torso.rotation.y = swing * 0.25
    end

    def build()
        @body = group(@root)

        pelvis = group(@body, 0, 5.2, 0)

        box(pelvis, 1.2, 0.5, 0.7, FRAME)
        box(pelvis, 0.5, 0.6, 0.3, TRIM, 0, -0.1, 0.4)

        build_skirt(pelvis)

        @hips = [ -1, 1 ].map { |side| build_leg(pelvis, side) }

        @torso = group(pelvis, 0, 0.3, 0)

        box(@torso, 0.5, 0.8, 0.4, FRAME, 0, 0.4, 0)

        chest = group(@torso, 0, 1.4, 0)

        box(chest, 1.5, 1.0, 0.9, ARMOR)
        box(chest, 0.9, 0.5, 0.2, TRIM, 0, 0.1, 0.5)
        box(chest, 0.7, 0.8, 0.5, ARMOR, 0, 0.1, -0.6)

        [ -1, 1 ].each do |side|
            fin = box(chest, 0.08, 2.6, 0.5, TRIM, side * 0.3, 0.6, -0.95)

            fin.rotation.z = side * -0.15
        end

        build_head(chest)

        @shoulders = [ -1, 1 ].map { |side| build_arm(chest, side) }

        build_sword(@hands[1])
    end

    def build_leg(pelvis, side)
        hip = group(pelvis, side * 0.4, -0.2, 0)

        box(hip, 0.4, 2.4, 0.45, FRAME, 0, -1.2, 0)
        box(hip, 0.48, 1.6, 0.4, ARMOR, 0, -1.1, 0.1)

        knee = group(hip, 0, -2.4, 0)

        @knees ||= []
        @knees << knee

        box(knee, 0.45, 2.4, 0.5, FRAME, 0, -1.2, 0)
        box(knee, 0.55, 1.9, 0.45, ARMOR, 0, -1.1, 0.12)

        guard = box(knee, 0.5, 0.7, 0.2, TRIM, 0, 0.1, 0.35)
        guard.rotation.x = -0.3

        box(knee, 0.55, 0.25, 1.3, FRAME, 0, -2.45, 0.3)
        box(knee, 0.4, 0.15, 0.5, TRIM, 0, -2.3, 0.75)

        hip
    end

    def build_skirt(pelvis)
        [
            [ 0, 0.42, 0.9, 0 ],
            [ 0, -0.42, 0.9, Math::PI ],
            [ -0.65, 0, 0.6, -Math::PI / 2 ],
            [ 0.65, 0, 0.6, Math::PI / 2 ]
        ].each do |x, z, width, angle|
            hinge = group(pelvis, x, 0, z)

            hinge.rotation.y = angle

            plate = box(hinge, width, 1.8, 0.08, ARMOR, 0, -0.9, 0.05)
            plate.rotation.x = 0.18

            box(hinge, width, 0.12, 0.1, TRIM, 0, -1.75, 0.2)
        end
    end

    def build_head(chest)
        neck = group(chest, 0, 0.7, 0.1)

        box(neck, 0.2, 0.3, 0.2, FRAME)

        head = group(neck, 0, 0.35, 0)

        box(head, 0.4, 0.42, 0.45, ARMOR)
        box(head, 0.32, 0.07, 0.05, EYE, 0, 0.02, 0.23)

        crest = box(head, 0.05, 0.5, 0.12, TRIM, 0, 0.35, 0.12)
        crest.rotation.x = -0.25

        [ -1, 1 ].each do |side|
            horn = box(head, 0.04, 0.05, 1.3, TRIM, side * 0.18, 0.2, -0.5)

            horn.rotation.x = -0.35
            horn.rotation.y = side * 0.25
        end
    end

    def build_arm(chest, side)
        shoulder = group(chest, side * 1.0, 0.25, 0)

        pauldron = box(shoulder, 0.75, 1.1, 1.2, ARMOR, side * 0.2, 0.15, 0)
        pauldron.rotation.z = side * -0.25

        box(shoulder, 0.1, 0.9, 1.25, TRIM, side * 0.6, 0.05, 0).rotation.z = side * -0.25

        box(shoulder, 0.32, 1.7, 0.35, FRAME, 0, -1.0, 0)

        elbow = group(shoulder, 0, -1.85, 0)

        elbow.rotation.x = -0.35

        box(elbow, 0.34, 1.6, 0.36, FRAME, 0, -0.8, 0)
        box(elbow, 0.42, 1.1, 0.42, ARMOR, 0, -0.75, 0.04)

        hand = group(elbow, 0, -1.75, 0)

        box(hand, 0.25, 0.3, 0.3, FRAME)

        @hands ||= []
        @hands << hand

        shoulder
    end

    def build_sword(hand)
        sword = group(hand, 0, 0, 0.1)

        sword.rotation.x = Math::PI / 2 - 0.35

        box(sword, 0.08, 0.6, 0.1, FRAME, 0, -0.25, 0)
        box(sword, 0.6, 0.08, 0.15, TRIM, 0, 0.08, 0)
        box(sword, 0.05, 4.2, 0.22, ARMOR, 0, 2.2, 0)
    end

    def group(parent, x = 0, y = 0, z = 0)
        group = Three::Group.new()

        group.position.set(x, y, z)

        parent.add(group)

        group
    end

    def box(parent, width, height, depth, material, x = 0, y = 0, z = 0)
        mesh = Three::Mesh.new(Three::BoxGeometry.new(width, height, depth), material)

        mesh.position.set(x, y, z)

        mesh.castShadow = true
        mesh.receiveShadow = true

        parent.add(mesh)

        mesh
    end
end
