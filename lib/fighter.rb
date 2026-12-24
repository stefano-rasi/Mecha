require 'opal'

# Melee combat state of one mecha: light combo, heavy attack, parry, dodge,
# hit reactions, posture and integrity. Timing only; Duel resolves contacts,
# Locomotion performs lunges and dodges, Mecha poses the arms.
class Fighter
    # Each attack: wind-up, active (can hit), recovery; damage, posture damage,
    # reach (m, centre to centre), lunge speed, and arc (1 / -1 side slash, 2 overhead).
    LIGHT = [
        { windup: 0.16, active: 0.12, recovery: 0.30, damage: 8, posture: 10, reach: 7.0, lunge: 7, arc: 1 },
        { windup: 0.14, active: 0.12, recovery: 0.30, damage: 8, posture: 10, reach: 7.0, lunge: 7, arc: -1 },
        { windup: 0.22, active: 0.14, recovery: 0.45, damage: 12, posture: 16, reach: 7.5, lunge: 9, arc: 2 }
    ]

    HEAVY = { windup: 0.5, active: 0.16, recovery: 0.55, damage: 22, posture: 32, reach: 8.0, lunge: 10, arc: 2, heavy: true }

    # A buffered press waits this long for the current action to allow it.
    BUFFER = 0.3

    # Light combo can continue once this much of the recovery has passed.
    COMBO_OPEN = 0.25

    PARRY_WINDOW = 0.2
    PARRY_RECOVERY = 0.35

    DODGE_TIME = 0.34
    DODGE_INVULNERABLE = [ 0.02, 0.26 ]
    DODGE_SPEED = 13
    DODGE_COOLDOWN = 0.45

    HITSTUN = 0.45
    RECOIL = 0.7
    STAGGER = 2.4

    POSTURE_MAX = 100
    POSTURE_RECOVERY = 14
    POSTURE_DELAY = 1.5

    attr_reader :state, :timer, :move, :phase, :integrity, :max_integrity, :posture, :combo, :hit_done

    # windup_scale > 1 slows wind-ups for readability (the sparring frame telegraphs).
    def initialize(max_integrity, windup_scale = 1)
        @max_integrity = max_integrity
        @windup_scale = windup_scale

        reset()
    end

    def reset()
        @integrity = @max_integrity
        @posture = 0
        @state = :idle
        @timer = 0
        @buffer = nil
        @dodge_cooldown = 0
        @posture_wait = 0
        @combo = 0
    end

    def destroyed?
        @integrity <= 0
    end

    def busy?
        @state != :idle
    end

    # Roots the mecha: no steering while attacking, parrying or reeling.
    def rooted?
        [ :attack, :parry, :hitstun, :recoil, :stagger, :down ].include?(@state)
    end

    # Turning towards the target is allowed during wind-up only.
    def tracking?
        @state == :idle || @state == :dodge || (@state == :attack && @phase == :windup)
    end

    def invulnerable?
        @state == :dodge && @timer >= DODGE_INVULNERABLE[0] && @timer <= DODGE_INVULNERABLE[1]
    end

    def parrying?
        @state == :parry && @timer <= PARRY_WINDOW
    end

    # The attack is in its active frames and hasn't connected yet.
    def striking?
        @state == :attack && @phase == :active && !@hit_done
    end

    def mark_hit()
        @hit_done = true
    end

    # Phase progress 0..1, for poses.
    def progress
        length = phase_length()

        length > 0 ? (@timer / length).clamp(0, 1) : 1
    end

    # :light, :heavy, :parry or :dodge.
    def request(action)
        @buffer = [ action, BUFFER ]
    end

    # Returns events: [:swing, move], [:strike, move], [:parry_start], [:dodge], [:recovered].
    def update(dt)
        events = []

        @dodge_cooldown = [ @dodge_cooldown - dt, 0 ].max

        recover_posture(dt)

        @timer += dt

        advance(events)

        if @buffer
            @buffer[1] -= dt

            @buffer = nil if @buffer[1] <= 0
        end

        try_buffered(events) if @buffer

        events
    end

    # A clean hit landed on this fighter.
    def take_hit(move)
        @integrity = [ @integrity - move[:damage], 0 ].max

        add_posture(move[:posture])

        return if @state == :stagger || @state == :down

        enter(@integrity <= 0 ? :down : (@posture >= POSTURE_MAX ? :stagger : :hitstun))
    end

    # This fighter's attack was parried.
    def parried(move)
        add_posture(move[:posture] * 1.5 + 12)

        enter(@posture >= POSTURE_MAX ? :stagger : :recoil)
    end

    # This fighter parried an attack: a little posture back.
    def parry_success()
        @posture = [ @posture - 10, 0 ].max
    end

    def break_posture()
        @posture = POSTURE_MAX

        enter(:stagger)
    end

    private

    def phase_length()
        case @state
        when :attack
            @phase == :windup ? @move[:windup] * @windup_scale : @move[@phase]
        when :parry then PARRY_WINDOW + PARRY_RECOVERY
        when :dodge then DODGE_TIME
        when :hitstun then HITSTUN
        when :recoil then RECOIL
        when :stagger then STAGGER
        when :down then STAGGER
        else 0
        end
    end

    def enter(state)
        @state = state
        @timer = 0

        if state == :stagger
            @posture_wait = STAGGER
            @combo = 0
        end
    end

    def advance(events)
        case @state
        when :attack then advance_attack(events)
        when :parry, :dodge, :hitstun, :recoil
            finish(events) if @timer >= phase_length()
        when :stagger
            if @timer >= STAGGER
                @posture = POSTURE_MAX * 0.5

                finish(events)
            end
        end
    end

    def advance_attack(events)
        return if @timer < phase_length()

        @timer -= phase_length()

        case @phase
        when :windup
            @phase = :active

            events << [ :strike, @move ]
        when :active
            @phase = :recovery
        when :recovery
            @combo = 0

            finish(events)
        end
    end

    def finish(events)
        @state = :idle
        @timer = 0

        events << [ :recovered ]
    end

    def try_buffered(events)
        action = @buffer[0]

        case action
        when :light
            if @state == :idle
                start_attack(LIGHT[0], 1, events)
            elsif combo_open? && @combo < LIGHT.length
                start_attack(LIGHT[@combo], @combo + 1, events)
            end
        when :heavy
            start_attack(HEAVY, 0, events) if @state == :idle || combo_open?
        when :parry
            if @state == :idle || recovering?
                enter(:parry)

                @buffer = nil

                events << [ :parry_start ]
            end
        when :dodge
            if @dodge_cooldown <= 0 && (@state == :idle || recovering?)
                enter(:dodge)

                @dodge_cooldown = DODGE_TIME + DODGE_COOLDOWN
                @buffer = nil

                events << [ :dodge ]
            end
        end
    end

    def combo_open?
        @state == :attack && @phase == :recovery && !@move[:heavy] && @timer >= @move[:recovery] * COMBO_OPEN
    end

    def recovering?
        @state == :attack && @phase == :recovery
    end

    def start_attack(move, combo, events)
        @state = :attack
        @phase = :windup
        @timer = 0
        @move = move
        @combo = combo
        @hit_done = false
        @buffer = nil

        events << [ :swing, move ]
    end

    def add_posture(amount)
        @posture = [ @posture + amount, POSTURE_MAX ].min
        @posture_wait = POSTURE_DELAY
    end

    def recover_posture(dt)
        @posture_wait -= dt

        return if @posture_wait > 0 || @state == :stagger

        @posture = [ @posture - POSTURE_RECOVERY * dt, 0 ].max
    end
end
