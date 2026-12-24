require 'opal'

# Heavy mecha movement: inertia, slow turning, short boost dashes, heavy jumps,
# and foot placement that keeps planted feet fixed on the ground.
# Pure math in world space; Mecha turns this state into a pose.
class Locomotion
    WALK_SPEED = 3.2
    RUN_SPEED = 5.5
    BACK_SPEED = 1.8

    ACCELERATION = 2.6
    BRAKING = 5.0
    AIR_CONTROL = 0.25

    TURN_SPEED = 1.1
    RUN_TURN_FACTOR = 0.65
    TURN_ACCELERATION = 3.0

    DASH_SPEED = 17
    DASH_TIME = 0.45
    DASH_COOLDOWN = 1.1

    JUMP_SPEED = 8.0
    GRAVITY = 22
    LAND_LAG = 0.4

    FOOT_SPACING = 0.45
    SETTLE_DISTANCE = 0.35
    FORCED_STEP = 2.4

    attr_reader :x, :y, :z, :yaw, :velocity, :acceleration, :feet,
                :airborne, :vertical_speed, :land_lag, :dash_amount, :dash_direction, :dash_cooldown

    # Optional: callable (x, y, z, dx, dz) -> [dx, dz] that slides a move along obstacles.
    attr_writer :collision

    # Optional: callable (x, z, ground) -> height of what a foot stands on there
    # (rocks, ruins); defaults to the terrain. The body itself follows the terrain.
    attr_writer :footing

    def initialize()
        @x = 0
        @y = 0
        @z = 0
        @yaw = 0

        @speed = 0
        @velocity = 0
        @acceleration = 0
        @turn_rate = 0

        @dash_timer = 0
        @dash_direction = 1
        @dash_cooldown = 0
        @dash_amount = 0

        @airborne = false
        @vertical_speed = 0
        @land_lag = 0

        @feet = [ -1, 1 ].map { |side| { side: side, x: 0, y: 0, z: 0, swing: false, t: 0 } }

        @placed = false
    end

    # input: forward (-1..1), turn (-1..1), run, jump, dash (the last two true only on the press frame).
    # Returns events: [:footstep, x, y, z, strength], [:land, strength], [:jump], [:dash, direction], [:bump, strength].
    def update(dt, input, terrain)
        events = []

        place_feet(terrain) unless @placed

        turn(dt, input)
        move(dt, input, events)
        vertical(dt, input, terrain, events)

        if @airborne
            tuck_feet()
        else
            step_feet(dt, terrain, events)
        end

        events
    end

    # Moves the mecha instantly, at rest; the feet are placed again on the next update.
    def teleport(x, z, yaw)
        @x = x
        @z = z
        @yaw = yaw

        @speed = 0
        @velocity = 0
        @turn_rate = 0
        @dash_timer = 0
        @dash_amount = 0
        @airborne = false
        @vertical_speed = 0

        @placed = false
    end

    def forward_x
        Math.sin(@yaw)
    end

    def forward_z
        Math.cos(@yaw)
    end

    private

    def turn(dt, input)
        factor = input[:run] ? RUN_TURN_FACTOR : 1
        factor *= AIR_CONTROL if @airborne

        @turn_rate = approach(@turn_rate, input[:turn] * TURN_SPEED * factor, TURN_ACCELERATION * dt)

        @yaw += @turn_rate * dt
    end

    def move(dt, input, events)
        forward = input[:forward]

        target = forward > 0 ? forward * (input[:run] ? RUN_SPEED : WALK_SPEED) : forward * BACK_SPEED

        target *= 0.25 if @land_lag > 0

        rate = target.abs > @speed.abs && target * @speed >= 0 ? ACCELERATION : BRAKING
        rate *= AIR_CONTROL if @airborne

        previous = @speed

        @speed = approach(@speed, target, rate * dt)
        @acceleration = dt > 0 ? (@speed - previous) / dt : 0

        @dash_cooldown = [ @dash_cooldown - dt, 0 ].max
        @land_lag = [ @land_lag - dt, 0 ].max

        if input[:dash] && @dash_cooldown <= 0 && @land_lag <= 0
            @dash_timer = DASH_TIME
            @dash_direction = forward < 0 ? -1 : 1
            @dash_cooldown = DASH_COOLDOWN

            events << [ :dash, @dash_direction ]
        end

        dash = 0

        if @dash_timer > 0
            @dash_timer = [ @dash_timer - dt, 0 ].max

            progress = 1 - @dash_timer / DASH_TIME

            dash = DASH_SPEED * @dash_direction * (1 - progress) ** 1.5
        end

        @dash_amount = dash.abs / DASH_SPEED
        @velocity = @speed + dash

        dx = forward_x * @velocity * dt
        dz = forward_z * @velocity * dt

        dx, dz = collide(dx, dz, dt, events) if @collision && dt > 0

        @x += dx
        @z += dz
    end

    # Slides the move along obstacles; speed can't build up against a wall,
    # and hitting one during a dash ends the dash with a bump.
    def collide(dx, dz, dt, events)
        wanted = Math.hypot(dx, dz)

        return [ dx, dz ] if wanted < 0.00001

        moved_x, moved_z = @collision.call(@x, @y, @z, dx, dz)

        ratio = Math.hypot(moved_x, moved_z) / wanted

        return [ moved_x, moved_z ] if ratio > 0.95

        along = (moved_x * forward_x + moved_z * forward_z) / dt

        if @dash_amount > 0.15 && ratio < 0.5
            events << [ :bump, @dash_amount ]

            @dash_timer = 0
            @dash_amount = 0
        end

        @speed = @speed > 0 ? [ @speed, [ along, 0 ].max ].min : [ @speed, [ along, 0 ].min ].max
        @velocity = along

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

            foot[:x] = hx + forward_x * @velocity * 0.08
            foot[:z] = hz + forward_z * @velocity * 0.08
            foot[:y] = @y + tuck
            foot[:swing] = false
        end
    end

    def step_feet(dt, terrain, events)
        skating = @dash_amount > 0.15

        duration = (0.62 - @velocity.abs * 0.05).clamp(0.34, 0.62)
        reach = @velocity * duration * 0.6

        @feet.each_with_index do |foot, index|
            other = @feet[1 - index]

            hx, hz = home(foot)

            # Boost dash: feet skid along the ground instead of stepping.
            if skating
                foot[:x] = hx + forward_x * @velocity * 0.04
                foot[:z] = hz + forward_z * @velocity * 0.04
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
                swing(foot, dt, hx, hz, reach, terrain, events)
            else
                distance = Math.hypot(foot[:x] - hx, foot[:z] - hz)

                threshold = [ SETTLE_DISTANCE, reach.abs ].max

                if (distance > threshold && !other[:swing]) || distance > FORCED_STEP
                    foot[:swing] = true
                    foot[:t] = 0
                    foot[:duration] = duration
                    foot[:lift] = 0.45 + @velocity.abs * 0.08
                    foot[:from] = [ foot[:x], foot[:y], foot[:z] ]
                end
            end
        end
    end

    def swing(foot, dt, hx, hz, reach, terrain, events)
        foot[:t] += dt / foot[:duration]

        t = foot[:t].clamp(0, 1)
        eased = t * t * (3 - 2 * t)

        target_x = hx + forward_x * reach
        target_z = hz + forward_z * reach
        target_y = surface(terrain, target_x, target_z)

        from = foot[:from]

        foot[:x] = from[0] + (target_x - from[0]) * eased
        foot[:z] = from[2] + (target_z - from[2]) * eased
        foot[:y] = from[1] + (target_y - from[1]) * eased + Math.sin(Math::PI * t) * foot[:lift]

        return if foot[:t] < 1

        foot[:swing] = false
        foot[:y] = target_y

        strength = 0.35 + 0.65 * (@velocity.abs / RUN_SPEED).clamp(0, 1)

        events << [ :footstep, foot[:x], foot[:y], foot[:z], strength ]
    end

    def surface(terrain, x, z)
        ground = terrain.height_at(x, z)

        @footing ? @footing.call(x, z, ground) : ground
    end

    def approach(value, target, step)
        if value < target
            [ value + step, target ].min
        else
            [ value - step, target ].max
        end
    end
end
