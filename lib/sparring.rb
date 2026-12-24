require 'opal'

require_relative 'noise'

# Behaviour of the sparring frame: keeps a fighting distance, circles the
# player, and attacks now and then with slowed, readable wind-ups.
class SparringAI
    CLOSE = 5.5
    FAR = 8.5
    ATTACK_RANGE = 7.5
    CHASE_RUN = 20

    attr_accessor :aggressive

    def initialize(combatant)
        @combatant = combatant
        @random = SeededRandom.new(777)
        @aggressive = true
        @attack_wait = 3
        @strafe = 1
        @strafe_wait = 2
    end

    # Movement input for the frame's Locomotion; requests attacks on its Fighter.
    def think(dt, player)
        fighter = @combatant[:fighter]
        me = @combatant[:mecha].motion
        other = player[:mecha].motion

        dx = other.x - me.x
        dz = other.z - me.z

        distance = [ Math.hypot(dx, dz), 0.001 ].max
        face = Math.atan2(dx, dz)

        @attack_wait -= dt
        @strafe_wait -= dt

        if @strafe_wait <= 0
            @strafe = -@strafe
            @strafe_wait = @random.range(1.5, 3.5)
        end

        move = [ 0, 0 ]

        unless fighter.busy? || fighter.destroyed?
            ux = dx / distance
            uz = dz / distance

            move = if distance > FAR
                [ ux, uz ]
            elsif distance < CLOSE
                [ -ux * 0.6, -uz * 0.6 ]
            else
                [ uz * 0.45 * @strafe, -ux * 0.45 * @strafe ]
            end

            if @aggressive && distance < ATTACK_RANGE && @attack_wait <= 0 && !player[:fighter].destroyed?
                fighter.request(@random.next_float() < 0.55 ? :heavy : :light)

                @attack_wait = @random.range(2.2, 4.0)
            end
        end

        {
            move: move,
            run: distance > CHASE_RUN,
            face: fighter.tracking? ? face : nil,
            hold: fighter.rooted?,
            jump: false,
            dash: false
        }
    end
end
