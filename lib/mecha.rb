require 'opal'

require 'lib/js/three'

class Mecha
    WALK_SPEED = 6
    TURN_SPEED = 1.8
    BOOST_SPEED = 14

    STRIDE_SPEED = 3.75

    REACH = 6
    HEALTH = 3

    FADE = 0.15

    ATTACK_START = 10 / 30.0
    ATTACK_END = 14 / 30.0

    ONE_SHOTS = %w[attack hit defeated]

    attr_reader :root

    def initialize(model, clips)
        @root = Three::Group.new()

        @root.add(model)

        @mixer = Three::AnimationMixer.new(model)

        @actions = clips.to_h { |clip| [clip.name, @mixer.clipAction(clip)] }

        ONE_SHOTS.each do |name|
            @actions[name].setLoop($$[:THREE].LoopOnce, 1)
            @actions[name].clampWhenFinished = true
        end

        @health = HEALTH

        play('idle')
    end

    def position
        @root.position
    end

    def yaw
        @root.rotation.y
    end

    def defeated?
        @state == 'defeated'
    end

    def distance_to(other)
        Math.hypot(other.position.x - position.x, other.position.z - position.z)
    end

    def angle_to(other)
        angle = Math.atan2(other.position.x - position.x, other.position.z - position.z) - yaw

        Math.atan2(Math.sin(angle), Math.cos(angle))
    end

    def update(dt, forward: 0, turn: 0, boost: false, attack: false)
        @time += dt

        @mixer.update(dt)

        return if busy?

        if attack
            @landed = false

            play('attack')
        else
            move(dt, forward, turn, boost)
        end
    end

    def strike(target)
        return if @state != 'attack' || @landed || !@time.between?(ATTACK_START, ATTACK_END)

        return if target.defeated? || distance_to(target) > REACH || angle_to(target).abs > 0.8

        @landed = true

        target.take_hit()
    end

    def take_hit()
        @health -= 1

        play(@health > 0 ? 'hit' : 'defeated')
    end

    private

    def busy?
        defeated? || (ONE_SHOTS.include?(@state) && @time < @actions[@state].getClip().duration)
    end

    def move(dt, forward, turn, boost)
        speed = forward * (boost ? BOOST_SPEED : WALK_SPEED)

        @root.rotation.y += turn * TURN_SPEED * dt

        @root.position.x += Math.sin(yaw) * speed * dt
        @root.position.z += Math.cos(yaw) * speed * dt

        @actions['walk'].timeScale = speed == 0 ? 1 : speed / STRIDE_SPEED

        if forward == 0 && turn == 0
            play('idle')
        else
            play(boost ? 'boost' : 'walk')
        end
    end

    def play(state)
        return if state == @state && !ONE_SHOTS.include?(state)

        action = @actions[state].reset()

        if @state && @state != state
            @actions[@state].fadeOut(FADE)

            action.fadeIn(FADE)
        end

        action.play()

        @state = state
        @time = 0
    end
end
