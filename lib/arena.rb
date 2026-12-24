require 'opal'

require_relative 'fighter'
require_relative 'duel'
require_relative 'sparring'

# The duel between the player and the sparring frame: combat input, lock-on,
# lunges and dodges, contact resolution, keeping the two frames apart, and
# the frame's destruction and respawn. Returns feedback for effects and HUD.
class Arena
    RIVAL_SPAWN = [ 14, 32, Math::PI ]

    LOCK_RANGE = 90
    LOCK_BREAK = 120
    LOCK_ANGLE = 60 * Math::PI / 180

    # Closest the two frames can stand (centre to centre).
    SEPARATION = 3.4

    # Attacks lunge only when the target is farther than this.
    LUNGE_MIN = 4.5
    LUNGE_TIME = 0.18

    RIVAL_RESPAWN = 5
    RIVAL_VANISH = 0.6
    PLAYER_RECOVER = 3

    attr_reader :player, :rival, :lock, :ai

    def initialize(player_mecha, rival_mecha)
        @player = { mecha: player_mecha, fighter: Fighter.new(100), name: 'MR-08' }
        @rival = { mecha: rival_mecha, fighter: Fighter.new(160, 1.8), name: 'SPARRING FRAME' }

        @ai = SparringAI.new(@rival)

        @lock = nil
        @rival_down = nil
        @player_down = nil
        @dodge_move = [ 0, 0 ]
    end

    def toggle_lock(camera_yaw)
        if @lock
            @lock = nil

            return
        end

        return if @rival[:fighter].destroyed?

        dx, dz, distance = offset(@player, @rival)

        return if distance > LOCK_RANGE

        @lock = @rival if Duel.angle(Math.atan2(dx, dz) - camera_yaw).abs < LOCK_ANGLE
    end

    # Yaw from the player to the locked target, or nil.
    def target_yaw
        return nil unless @lock

        dx, dz, _ = offset(@player, @lock)

        Math.atan2(dx, dz)
    end

    def reset_rival()
        @rival[:fighter].reset()
        @rival[:mecha].motion.teleport(*RIVAL_SPAWN)
        @rival[:mecha].visible = true
        @rival_down = nil
    end

    def restore_player()
        @player[:fighter].reset()
        @player_down = nil
    end

    # controls: move [x, z], run, jump, dash, light, heavy, parry, dodge (press flags).
    # Returns { player: locomotion events, rival: locomotion events, feedback: [...] }.
    def update(dt, controls, terrain)
        feedback = []

        fighter = @player[:fighter]

        fighter.request(:light) if controls[:light]
        fighter.request(:heavy) if controls[:heavy]
        fighter.request(:parry) if controls[:parry]

        if controls[:dodge]
            fighter.request(:dodge)

            @dodge_move = controls[:move]
        end

        player_input = {
            move: controls[:move],
            run: controls[:run],
            jump: controls[:jump] && !fighter.busy?,
            dash: controls[:dash] && !fighter.rooted?,
            face: fighter.tracking? ? target_yaw : nil,
            hold: fighter.rooted?
        }

        rival_input = @ai.think(dt, @player)

        fighter_events(@player, @rival, dt, feedback)
        fighter_events(@rival, @player, dt, feedback)

        player_events = @player[:mecha].update(dt, player_input, terrain, fighter)
        rival_events = @rival[:mecha].update(dt, rival_input, terrain, @rival[:fighter])

        separate()

        [ Duel.resolve(@player, @rival), Duel.resolve(@rival, @player) ].compact.each { |event| feedback << event }

        downs(dt, feedback)

        @lock = nil if @lock && (@lock[:fighter].destroyed? || offset(@player, @lock)[2] > LOCK_BREAK)

        { player: player_events, rival: rival_events, feedback: feedback }
    end

    def debug_line
        fighter = @rival[:fighter]

        "avversario #{offset(@player, @rival)[2].round(1)} m   #{fighter.state}   postura #{fighter.posture.round}   integrità #{fighter.integrity.round}"
    end

    private

    def offset(from, to)
        a = from[:mecha].motion
        b = to[:mecha].motion

        dx = b.x - a.x
        dz = b.z - a.z

        [ dx, dz, Math.hypot(dx, dz) ]
    end

    def fighter_events(combatant, other, dt, feedback)
        motion = combatant[:mecha].motion

        combatant[:fighter].update(dt).each do |event|
            case event[0]
            when :swing
                feedback << [ :swing, combatant, event[1] ]
            when :strike
                move = event[1]

                if offset(combatant, other)[2] > LUNGE_MIN
                    motion.impulse(motion.forward_x, motion.forward_z, move[:lunge], LUNGE_TIME, :lunge)
                end
            when :dodge
                direction = combatant.equal?(@player) ? @dodge_move : [ 0, 0 ]

                direction = [ -motion.forward_x, -motion.forward_z ] if Math.hypot(direction[0], direction[1]) < 0.1

                motion.impulse(direction[0], direction[1], Fighter::DODGE_SPEED, Fighter::DODGE_TIME, :dodge)

                feedback << [ :dodge, combatant ]
            end
        end
    end

    # The frames push each other apart instead of overlapping.
    def separate()
        return if @rival[:fighter].destroyed?

        dx, dz, distance = offset(@player, @rival)

        return if distance >= SEPARATION || distance < 0.001

        push = (SEPARATION - distance) / 2

        @player[:mecha].motion.nudge(-dx / distance * push, -dz / distance * push)
        @rival[:mecha].motion.nudge(dx / distance * push, dz / distance * push)
    end

    def downs(dt, feedback)
        if @rival[:fighter].destroyed?
            if @rival_down.nil?
                @rival_down = RIVAL_RESPAWN
                @lock = nil

                feedback << [ :destroyed, @rival ]
            else
                @rival_down -= dt

                @rival[:mecha].visible = false if @rival_down < RIVAL_RESPAWN - RIVAL_VANISH

                if @rival_down <= 0
                    reset_rival()

                    feedback << [ :respawn, @rival ]
                end
            end
        end

        return unless @player[:fighter].destroyed?

        if @player_down.nil?
            @player_down = PLAYER_RECOVER

            feedback << [ :down, @player ]
        else
            @player_down -= dt

            restore_player() if @player_down <= 0
        end
    end
end
