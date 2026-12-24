require 'opal'

require 'lib/js/three'

class Mecha
    HEIGHT = 9.5

    RUN_SPEED = 14
    WALK_SPEED = 6
    TURN_SPEED = 1.8

    attr_reader :root

    def initialize()
        @root = Three::Group.new()
    end

    def model=(model)
        box = Three::Box3.new().setFromObject(model)

        scale = HEIGHT / (box.max.y - box.min.y)

        model.scale.setScalar(scale)
        model.position.y = -box.min.y * scale

        model.traverse do |object|
            object = Native(object)

            object.castShadow = true
            object.receiveShadow = true
        end

        @root.add(model)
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
    end
end
