require 'opal'

# Heavy mecha movement: camera-relative steering with inertia, turning towards
# the move direction (or a lock-on target, while strafing), short impulses
# (boost dash, dodge, attack lunges), heavy jumps, and foot placement that
# keeps planted feet fixed on the ground.
# Pure math in world space; Mecha turns this state into a pose.
class Locomotion
    WALK_SPEED = 3.2
    RUN_SPEED = 5.5
    BACK_SPEED = 2.0

    ACCELERATION = 4.0
    BRAKING = 6.0
    AIR_CONTROL = 0.25

    TURN_SPEED = 2.2
    FACING_TURN_SPEED = 3.5

    DASH_SPEED = 17
    DASH_TIME = 0.45
    DASH_COOLDOWN = 1.1

    JUMP_SPEED = 8.0
    GRAVITY = 22
    LAND_LAG = 0.4

    FOOT_SPACING = 0.45
    SETTLE_DISTANCE = 0.35
    FORCED_STEP = 2.4

    attr_reader :x, :y, :z, :yaw, :acceleration, :feet, :airborne, :vertical_speed, :land_lag,
                :dash_amount, :dash_cooldown, :impulse_amount, :impulse_x, :impulse_z

    # Optional: callable (x, y, z, dx, dz) -> [dx, dz] that slides a move along obstacles.
    attr_accessor :collision

    # Optional: callable (x, z, ground) -> height of what a foot stands on there
    # (rocks, ruins); defaults to the terrain. The body itself follows the terrain.
    attr_writer :footing

    def initialize(x = 0, z = 0, yaw = 0)
        @x = x
        @y = 0
        @z = z
        @yaw = yaw

        @vel_x = 0
        @vel_z = 0
        @moved_x = 0
        @moved_z = 0
        @acceleration = 0

        @impulse = nil
        @impulse_amount = 0
        @impulse_x = 0
        @impulse_z = 0
        @dash_amount = 0
        @dash_cooldown = 0

        @airborne = false
        @vertical_speed = 0
        @land_lag = 0

        @feet = [ -1, 1 ].map { |side| { side: side, x: 0, y: 0, z: 0, swing: false, t: 0 } }

        @placed = false
    end

    # input: move [x, z] in world space (length up to 1), run, jump, dash (press frame only),
    # face (yaw to turn towards, e.g. a lock-on target; nil turns towards the move),
    # hold (true while an action roots the mecha: no steering input).
    # Returns events: [:footstep, x, y, z, strength], [:land, strength], [:jump], [:dash], [:bump, strength].
    def update(dt, input, terrain)
        events = []

        place_feet(terrain) unless @placed

        steer(dt, input)
        move(dt, input, events)
        vertical(dt, input, terrain, events)

        if @airborne
            tuck_feet()
        else
            step_feet(dt, terrain, events)
        end

        events
    end

    # A short burst along a world direction that fades out (dash, dodge, lunge, knockback).
    def impulse(direction_x, direction_z, speed, time, kind)
        length = Math.hypot(direction_x, direction_z)

        return if length < 0.0001

        @impulse = { x: direction_x / length, z: direction_z / length, speed: speed, time: time, left: time, kind: kind }
    end

    # Moves the mecha instantly, at rest; the feet are placed again on the next update.
    def teleport(x, z, yaw)
        @x = x
        @z = z
        @yaw = yaw

        @vel_x = 0
        @vel_z = 0
        @moved_x = 0
        @moved_z = 0
        @impulse = nil
        @airborne = false
        @vertical_speed = 0

        @placed = false
    end

    # Shifts the mecha without changing its motion (used to keep frames apart).
    def nudge(dx, dz)
        @x += dx
        @z += dz
    end

    def forward_x
        Math.sin(@yaw)
    end

    def forward_z
        Math.cos(@yaw)
    end

    # Actual ground speed this frame (impulses included).
    def speed
        Math.hypot(@moved_x, @moved_z)
    end

    # Actual speed along the facing direction (negative when backing up).
    def forward_speed
        @moved_x * forward_x + @moved_z * forward_z
    end

    private

    def steer(dt, input)
        move = input[:move]

        target = input[:face]
        target ||= Math.atan2(move[0], move[1]) if !input[:hold] && Math.hypot(move[0], move[1]) > 0.1

        return unless target

        rate = input[:face] ? FACING_TURN_SPEED : TURN_SPEED
        rate *= AIR_CONTROL if @airborne

        difference = (target - @yaw + Math::PI) % (Math::PI * 2) - Math::PI

        @yaw += difference.clamp(-rate * dt, rate * dt)
    end

    def move(dt, input, events)
        move = input[:hold] ? [ 0, 0 ] : input[:move]

        magnitude = [ Math.hypot(move[0], move[1]), 1 ].min

        top = input[:run] ? RUN_SPEED : WALK_SPEED

        # Backing away from a target is slower.
        if input[:face] && magnitude > 0.1 && (move[0] * forward_x + move[1] * forward_z) / magnitude < -0.3
            top = BACK_SPEED
        end

        top *= 0.25 if @land_lag > 0

        length = [ Math.hypot(move[0], move[1]), 0.0001 ].max

        target_x = move[0] / length * magnitude * top
        target_z = move[1] / length * magnitude * top

        accelerate(dt, target_x, target_z)

        @dash_cooldown = [ @dash_cooldown - dt, 0 ].max
        @land_lag = [ @land_lag - dt, 0 ].max

        if input[:dash] && @dash_cooldown <= 0 && @land_lag <= 0
            direction = magnitude > 0.1 ? move : [ forward_x, forward_z ]

            impulse(direction[0], direction[1], DASH_SPEED, DASH_TIME, :dash)

            @dash_cooldown = DASH_COOLDOWN

            events << [ :dash ]
        end

        advance_impulse(dt)

        dx = (@vel_x + @impulse_x) * dt
        dz = (@vel_z + @impulse_z) * dt

        dx, dz = collide(dx, dz, dt, events) if @collision && dt > 0

        @x += dx
        @z += dz

        @moved_x = dt > 0 ? dx / dt : 0
        @moved_z = dt > 0 ? dz / dt : 0
    end

    def accelerate(dt, target_x, target_z)
        previous = @vel_x * forward_x + @vel_z * forward_z

        delta_x = target_x - @vel_x
        delta_z = target_z - @vel_z

        distance = Math.hypot(delta_x, delta_z)

        rate = Math.hypot(target_x, target_z) > Math.hypot(@vel_x, @vel_z) ? ACCELERATION : BRAKING
        rate *= AIR_CONTROL if @airborne

        step = rate * dt

        if distance > step
            delta_x *= step / distance
            delta_z *= step / distance
        end

        @vel_x += delta_x
        @vel_z += delta_z

        current = @vel_x * forward_x + @vel_z * forward_z

        @acceleration = dt > 0 ? (current - previous) / dt : 0
    end

    def advance_impulse(dt)
        @impulse_x = 0
        @impulse_z = 0
        @impulse_amount = 0
        @dash_amount = 0

        return unless @impulse

        @impulse[:left] = [ @impulse[:left] - dt, 0 ].max

        fade = (@impulse[:left] / @impulse[:time]) ** 1.5
        speed = @impulse[:speed] * fade

        @impulse_x = @impulse[:x] * speed
        @impulse_z = @impulse[:z] * speed
        @impulse_amount = speed / DASH_SPEED
        @dash_amount = @impulse[:kind] == :dash ? fade : 0

        @impulse = nil if @impulse[:left] <= 0
    end

    # Slides the move along obstacles; velocity can't build up against a wall,
    # and hitting one during a dash or dodge ends it with a bump.
    def collide(dx, dz, dt, events)
        wanted = Math.hypot(dx, dz)

        return [ dx, dz ] if wanted < 0.00001

        moved_x, moved_z = @collision.call(@x, @y, @z, dx, dz)

        ratio = Math.hypot(moved_x, moved_z) / wanted

        return [ moved_x, moved_z ] if ratio > 0.95

        if @impulse && @impulse_amount > 0.15 && ratio < 0.5
            events << [ :bump, @impulse_amount ]

            @impulse = nil
        end

        @vel_x = moved_x / dt
        @vel_z = moved_z / dt

        [ moved_x, moved_z ]
    end

    def vertical(dt, input, terrain, events)
        ground = terrain.height_at(@x, @z)

        if input[:jump] && !@airborne && @land_lag <= 0
            @airborne = true
            @vertical_speed = JUMP_SPEED

            events << [ :jump ]
        end

        unless @airborne
            @y = ground

            return
        end

        @vertical_speed -= GRAVITY * dt

        @y += @vertical_speed * dt

        return if @y > ground

        strength = (-@vertical_speed / JUMP_SPEED).clamp(0.3, 1.5)

        @y = ground
        @airborne = false
        @vertical_speed = 0
        @land_lag = LAND_LAG * strength

        land_feet(terrain)

        events << [ :land, strength ]
    end

    def home(foot)
        offset = foot[:side] * FOOT_SPACING

        [ @x + Math.cos(@yaw) * offset, @z - Math.sin(@yaw) * offset ]
    end

    def place_feet(terrain)
        land_feet(terrain)

        @placed = true
    end

    def land_feet(terrain)
        @feet.each do |foot|
            hx, hz = home(foot)

            foot[:x] = hx
            foot[:z] = hz
            foot[:y] = surface(terrain, hx, hz)
            foot[:swing] = false
            foot[:skating] = false
        end
    end

    # In the air the legs pull up while rising and reach down before landing.
    def tuck_feet()
        tuck = @vertical_speed > 0 ? 0.9 : 0.3

        @feet.each do |foot|
            hx, hz = home(foot)

            foot[:x] = hx + @moved_x * 0.08
            foot[:z] = hz + @moved_z * 0.08
            foot[:y] = @y + tuck
            foot[:swing] = false
        end
    end

    def step_feet(dt, terrain, events)
        skating = @impulse_amount > 0.15

        duration = (0.62 - speed * 0.05).clamp(0.34, 0.62)
        reach_x = @moved_x * duration * 0.6
        reach_z = @moved_z * duration * 0.6
        reach = Math.hypot(reach_x, reach_z)

        @feet.each_with_index do |foot, index|
            other = @feet[1 - index]

            hx, hz = home(foot)

            # Dash or dodge: feet skid along the ground instead of stepping.
            if skating
                foot[:x] = hx + @moved_x * 0.04
                foot[:z] = hz + @moved_z * 0.04
                foot[:y] = surface(terrain, foot[:x], foot[:z]) + 0.12
                foot[:swing] = false
                foot[:skating] = true

                next
            end

            if foot[:skating]
                foot[:skating] = false
                foot[:y] = surface(terrain, foot[:x], foot[:z])
            end

            if foot[:swing]
                swing(foot, dt, hx + reach_x, hz + reach_z, terrain, events)
            else
                distance = Math.hypot(foot[:x] - hx, foot[:z] - hz)

                threshold = [ SETTLE_DISTANCE, reach ].max

                if (distance > threshold && !other[:swing]) || distance > FORCED_STEP
                    foot[:swing] = true
                    foot[:t] = 0
                    foot[:duration] = duration
                    foot[:lift] = 0.45 + speed * 0.08
                    foot[:from] = [ foot[:x], foot[:y], foot[:z] ]
                end
            end
        end
    end

    def swing(foot, dt, target_x, target_z, terrain, events)
        foot[:t] += dt / foot[:duration]

        t = foot[:t].clamp(0, 1)
        eased = t * t * (3 - 2 * t)

        target_y = surface(terrain, target_x, target_z)

        from = foot[:from]

        foot[:x] = from[0] + (target_x - from[0]) * eased
        foot[:z] = from[2] + (target_z - from[2]) * eased
        foot[:y] = from[1] + (target_y - from[1]) * eased + Math.sin(Math::PI * t) * foot[:lift]

        return if foot[:t] < 1

        foot[:swing] = false
        foot[:y] = target_y

        strength = 0.35 + 0.65 * (speed / RUN_SPEED).clamp(0, 1)

        events << [ :footstep, foot[:x], foot[:y], foot[:z], strength ]
    end

    def surface(terrain, x, z)
        ground = terrain.height_at(x, z)

        @footing ? @footing.call(x, z, ground) : ground
    end
end
