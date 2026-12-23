require 'opal'

require 'lib/js/three'

require_relative 'locomotion'

class Mecha
    # Leg geometry, in body space: hip joint height, bone lengths, ankle above the sole.
    HIP_HEIGHT = 5.0
    HIP_WIDTH = 0.4
    THIGH = 2.4
    SHIN = 2.4
    ANKLE_HEIGHT = 0.175

    STAND_HEIGHT = 4.75
    RUN_CROUCH = 0.35
    LAND_CROUCH = 0.45

    EYE = Three::MeshStandardMaterial.new({ color: 'black', emissive: 'hsl(190, 100%, 60%)', emissiveIntensity: 2 })
    TRIM = Three::MeshStandardMaterial.new({ color: 'hsl(45, 80%, 50%)', roughness: 0.3, metalness: 0.8 })
    ARMOR = Three::MeshStandardMaterial.new({ color: 'hsl(40, 30%, 92%)', roughness: 0.4, metalness: 0.2 })
    FRAME = Three::MeshStandardMaterial.new({ color: 'hsl(220, 10%, 22%)', roughness: 0.7, metalness: 0.5 })

    MATERIALS = [ EYE, TRIM, ARMOR, FRAME ]

    attr_reader :root, :motion

    def initialize()
        @root = Three::Group.new()

        @motion = Locomotion.new

        @hip_height = STAND_HEIGHT
        @lean = 0
        @sway = 0
        @dip = 0
        @dip_velocity = 0
        @arm_swing = [ 0, 0 ]

        build()
    end

    def position
        @root.position
    end

    def yaw
        @root.rotation.y
    end

    # Back thruster nozzles in world space (approximate, from the root).
    def nozzles
        right_x = Math.cos(@motion.yaw)
        right_z = -Math.sin(@motion.yaw)

        back_x = @motion.x - @motion.forward_x * 1.2
        back_z = @motion.z - @motion.forward_z * 1.2

        [ -1, 1 ].map { |side| [ back_x + right_x * side * 0.35, @motion.y + 7.4 + @body.position.y, back_z + right_z * side * 0.35 ] }
    end

    # Returns the locomotion events of this frame (footsteps, jump, land, dash).
    def update(dt, input, terrain)
        events = @motion.update(dt, input, terrain)

        @root.position.set(@motion.x, @motion.y, @motion.z)
        @root.rotation.y = @motion.yaw

        pose(dt, events)

        events
    end

    private

    def pose(dt, events)
        motion = @motion

        effort = (motion.velocity.abs / Locomotion::RUN_SPEED).clamp(0, 1)

        settle(dt, events)

        feet = motion.feet.map { |foot| local_foot(foot) }

        crouch = STAND_HEIGHT - RUN_CROUCH * effort - (motion.land_lag > 0 ? LAND_CROUCH : 0)

        @hip_height += (crouch - @hip_height) * [ dt * 6, 1 ].min

        bob = 0
        sway = 0

        motion.feet.each do |foot|
            next unless foot[:swing]

            arc = Math.sin(Math::PI * foot[:t].clamp(0, 1))

            bob += arc * 0.12
            sway -= foot[:side] * arc * 0.12
        end

        @sway += (sway - @sway) * [ dt * 8, 1 ].min

        # On slopes, lower the body so the downhill foot can still reach the ground.
        lowest = [ feet[0][1], feet[1][1], 0 ].min

        @body.position.set(@sway, @hip_height - HIP_HEIGHT + bob + @dip + lowest * 0.9, 0)

        lean = 0.04 + 0.08 * effort * (motion.velocity < 0 ? -1 : 1) + (motion.acceleration * 0.025).clamp(-0.1, 0.12)
        lean += motion.dash_amount * 0.3 * motion.dash_direction
        lean -= 0.06 if motion.airborne

        @lean += (lean - @lean) * [ dt * 5, 1 ].min

        @body.rotation.x = @lean

        feet.each_with_index { |foot, index| solve_leg(index, foot) }

        pose_upper_body(dt, feet)
    end

    # A damped spring: footsteps and landings push the body down, it recovers.
    def settle(dt, events)
        events.each do |event|
            case event[0]
            when :footstep then @dip_velocity -= 0.9 * event[4]
            when :land then @dip_velocity -= 5.0 * event[1]
            end
        end

        @dip_velocity += (-70 * @dip - 11 * @dip_velocity) * dt
        @dip += @dip_velocity * dt
    end

    # World foot position to root space.
    def local_foot(foot)
        dx = foot[:x] - @motion.x
        dz = foot[:z] - @motion.z

        cos = Math.cos(@motion.yaw)
        sin = Math.sin(@motion.yaw)

        [ dx * cos - dz * sin, foot[:y] - @motion.y, dx * sin + dz * cos ]
    end

    # Two-bone IK in the leg's plane: hip pitch and roll, knee bend, ankle keeps the foot level.
    def solve_leg(index, foot)
        side = index == 0 ? -1 : 1

        px = foot[0] - @body.position.x
        py = foot[1] + ANKLE_HEIGHT - @body.position.y
        pz = foot[2]

        cos = Math.cos(@lean)
        sin = Math.sin(@lean)

        down = HIP_HEIGHT - (py * cos + pz * sin)
        forward = -py * sin + pz * cos
        lateral = px - side * HIP_WIDTH

        reach = Math.sqrt(down * down + forward * forward).clamp(0.5, THIGH + SHIN - 0.001)

        bend = Math.acos(((reach * reach - THIGH * THIGH - SHIN * SHIN) / (2 * THIGH * SHIN)).clamp(-1, 1))
        alpha = Math.atan2(forward, down)
        beta = Math.acos(((THIGH * THIGH + reach * reach - SHIN * SHIN) / (2 * THIGH * reach)).clamp(-1, 1))

        hip = @hips[index]

        hip.rotation.x = -(alpha + beta)
        hip.rotation.z = Math.atan2(lateral, down)

        @knees[index].rotation.x = bend
        @ankles[index].rotation.x = -(hip.rotation.x + bend + @lean)
    end

    # Arms swing against the opposite leg; the torso twists against the hips.
    def pose_upper_body(dt, feet)
        motion = @motion

        left_forward = feet[0][2]
        right_forward = feet[1][2]

        targets = [ -0.22 * right_forward, -0.3 - 0.15 * left_forward ]

        if motion.dash_amount > 0.1
            targets = targets.map { |value| value + 0.5 * motion.dash_amount * motion.dash_direction }
        elsif motion.airborne
            targets = targets.map { |value| value - 0.25 }
        end

        @arm_swing = [ 0, 1 ].map { |i| @arm_swing[i] + (targets[i] - @arm_swing[i]) * [ dt * 6, 1 ].min }

        @shoulders[0].rotation.x = @arm_swing[0]
        @shoulders[1].rotation.x = @arm_swing[1]

        @torso.rotation.y = (left_forward - right_forward) * 0.06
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

        ankle = group(knee, 0, -2.4, 0)

        @ankles ||= []
        @ankles << ankle

        box(ankle, 0.55, 0.25, 1.3, FRAME, 0, -0.05, 0.3)
        box(ankle, 0.4, 0.15, 0.5, TRIM, 0, 0.1, 0.75)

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

            flare = group(hinge)

            flare.rotation.x = -0.18

            box(flare, width, 1.8, 0.08, ARMOR, 0, -0.9, 0.05)
            box(flare, width, 0.12, 0.1, TRIM, 0, -1.75, 0.1)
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
