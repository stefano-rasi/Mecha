# backtick_javascript: true

require 'opal'

require 'lib/js/three'

require_relative 'mecha'
require_relative 'skeleton'

class ModelMecha < Mecha
    HEIGHT = 9.5

    attr_reader :model_materials

    def load(model, skin)
        mesh = find_mesh(model)

        skinned = Three::SkinnedMesh.new(mesh.geometry, mesh.material)

        skinned.castShadow = true
        skinned.receiveShadow = true
        skinned.frustumCulled = false

        @model_materials = [ mesh.material ]

        add_skin(mesh.geometry, skin)

        bones = build_bones(skinned)

        skinned.updateMatrixWorld(true)
        skinned.bind(Three::Skeleton.new(Skeleton::BONES.map { |bone| bones[bone[:name]] }))

        box = Three::Box3.new().setFromObject(model)

        @scale = HEIGHT / (box.max.y - box.min.y)
        @offset = -box.min.y * @scale

        holder = Three::Group.new()

        holder.scale.setScalar(@scale)
        holder.position.y = @offset

        holder.add(skinned)

        @body.add(holder)

        @hips = [ bones[:right_thigh], bones[:left_thigh] ]
        @knees = [ bones[:right_shin], bones[:left_shin] ]
        @ankles = [ bones[:right_foot], bones[:left_foot] ]
        @shoulders = [ bones[:left_upper_arm], bones[:right_upper_arm] ]
        @torso = bones[:chest]

        @legs = [ :right, :left ].map { |side| rest_leg(side) }
    end

    private

    def build()
        @body = Three::Group.new()

        @root.add(@body)

        @hips = [ Three::Object3D.new(), Three::Object3D.new() ]
        @knees = [ Three::Object3D.new(), Three::Object3D.new() ]
        @ankles = [ Three::Object3D.new(), Three::Object3D.new() ]
        @shoulders = [ Three::Object3D.new(), Three::Object3D.new() ]
        @torso = Three::Object3D.new()
    end

    def glow(dt)
    end

    def solve_leg(index, foot)
        return unless @legs

        leg = @legs[index]

        side = index == 0 ? -1 : 1

        px = foot[0] - @body.position.x
        py = foot[1] + leg[:ankle_height] - @body.position.y
        pz = foot[2]

        cos = Math.cos(@lean)
        sin = Math.sin(@lean)

        down = leg[:hip_y] - (py * cos + pz * sin)
        forward = -py * sin + pz * cos - leg[:hip_z]
        lateral = px - side * HIP_WIDTH

        pitch, bend = two_bone(down, forward, leg)

        hip = @hips[index]
        knee = @knees[index]

        hip.rotation.x = pitch - leg[:rest_pitch]
        hip.rotation.z = Math.atan2(lateral, down)

        knee.rotation.x = bend - leg[:rest_bend]

        @ankles[index].rotation.x = -(hip.rotation.x + knee.rotation.x + @lean)
    end

    def two_bone(down, forward, leg)
        thigh = leg[:thigh]
        shin = leg[:shin]

        reach = Math.sqrt(down * down + forward * forward).clamp(0.5, thigh + shin - 0.001)

        bend = Math.acos(((reach * reach - thigh * thigh - shin * shin) / (2 * thigh * shin)).clamp(-1, 1))
        alpha = Math.atan2(forward, down)
        beta = Math.acos(((thigh * thigh + reach * reach - shin * shin) / (2 * thigh * reach)).clamp(-1, 1))

        [ -(alpha + beta), bend ]
    end

    def rest_leg(side)
        hip, knee, ankle = [ :hip, :knee, :ankle ].map do |joint|
            x, y, z = Skeleton::JOINTS[:"#{side}_#{joint}"]

            [ x * @scale, y * @scale + @offset, z * @scale ]
        end

        leg = {
            hip_y: hip[1],
            hip_z: hip[2],
            ankle_height: ankle[1],
            thigh: distance(hip, knee),
            shin: distance(knee, ankle)
        }

        leg[:rest_pitch], leg[:rest_bend] = two_bone(hip[1] - ankle[1], ankle[2] - hip[2], leg)

        leg
    end

    def distance(a, b)
        Math.sqrt((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2 + (a[2] - b[2]) ** 2)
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
