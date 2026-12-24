# backtick_javascript: true

require 'opal'

require 'lib/js/three'

require_relative 'skeleton'

class Mecha
    HEIGHT = 9.5

    RUN_SPEED = 14
    WALK_SPEED = 6
    TURN_SPEED = 1.8

    STRIDE = 0.5
    ARM_SWING = 0.15
    BOB = 0.03

    attr_reader :root, :materials

    def initialize()
        @root = Three::Group.new()

        @phase = 0
        @gait = 0
    end

    def load(model, skin)
        mesh = find_mesh(model)

        skinned = Three::SkinnedMesh.new(mesh.geometry, mesh.material)

        @materials = [ mesh.material ]

        skinned.castShadow = true
        skinned.receiveShadow = true
        skinned.frustumCulled = false

        add_skin(mesh.geometry, skin)

        @bones = build_bones(skinned)

        skinned.updateMatrixWorld(true)
        skinned.bind(Three::Skeleton.new(Skeleton::BONES.map { |bone| @bones[bone[:name]] }))

        box = Three::Box3.new().setFromObject(model)

        scale = HEIGHT / (box.max.y - box.min.y)

        holder = Three::Group.new()

        holder.scale.setScalar(scale)
        holder.position.y = -box.min.y * scale

        holder.add(skinned)

        @root.add(holder)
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

        animate(dt, forward, turn, run) if @bones
    end

    private

    def animate(dt, forward, turn, run)
        moving = forward != 0 || turn != 0

        target = moving ? (run ? 1.4 : 1) : 0

        @gait += (target - @gait) * [dt * 6, 1].min

        direction = forward < 0 ? -1 : 1

        @phase += dt * (run ? 7 : 4.5) * direction if moving

        swing = Math.sin(@phase) * STRIDE * @gait

        @bones[:right_thigh].rotation.x = swing
        @bones[:left_thigh].rotation.x = -swing

        @bones[:right_shin].rotation.x = [Math.cos(@phase), 0].max * 0.9 * @gait
        @bones[:left_shin].rotation.x = [-Math.cos(@phase), 0].max * 0.9 * @gait

        @bones[:right_upper_arm].rotation.x = -swing * ARM_SWING / STRIDE
        @bones[:left_upper_arm].rotation.x = swing * ARM_SWING / STRIDE

        @bones[:pelvis].position.y = Skeleton::JOINTS[:pelvis][1] + Math.cos(@phase).abs * BOB * @gait
        @bones[:chest].rotation.y = swing * 0.2
    end

    def find_mesh(model)
        mesh = nil

        model.traverse do |object|
            object = Native(object)

            mesh = object if object.isMesh
        end

        mesh
    end

    def add_skin(geometry, skin)
        count = geometry.attributes.position.count

        %x{
            var labels = new Uint8Array(#{skin});
            var indices = new Uint16Array(#{count} * 4);
            var weights = new Float32Array(#{count} * 4);

            for (var i = 0; i < #{count}; i++) {
                indices[i * 4] = labels[i];
                weights[i * 4] = 1;
            }

            #{geometry.to_n}.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(indices, 4));
            #{geometry.to_n}.setAttribute('skinWeight', new THREE.Float32BufferAttribute(weights, 4));
        }
    end

    def build_bones(skinned)
        bones = {}

        Skeleton::BONES.each do |bone|
            object = Three::Bone.new()

            head = Skeleton::JOINTS[bone[:head]]

            if bone[:parent]
                parent_head = Skeleton::JOINTS[Skeleton::BONES[Skeleton.index(bone[:parent])][:head]]

                object.position.set(head[0] - parent_head[0], head[1] - parent_head[1], head[2] - parent_head[2])

                bones[bone[:parent]].add(object)
            else
                object.position.set(*head)

                skinned.add(object)
            end

            bones[bone[:name]] = object
        end

        bones
    end
end
