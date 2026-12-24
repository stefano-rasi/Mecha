require 'opal'

require 'lib/js/three'
require 'lib/js/window'
require 'lib/js/console'
require 'lib/js/document'

require_relative 'height_fog'
require_relative 'time_of_day'
require_relative 'terrain'
require_relative 'scenery'
require_relative 'atmosphere'
require_relative 'post_processing'
require_relative 'debug_overlay'
require_relative 'effects'
require_relative 'physics'
require_relative 'destruction'
require_relative 'hud'
require_relative 'menu'
require_relative 'mecha'

class Game
    CAMERA_HEIGHT = 9
    CAMERA_DISTANCE = 16
    CAMERA_LOOK_HEIGHT = 5

    CAMERA_RADIUS = Math.hypot(CAMERA_DISTANCE, CAMERA_HEIGHT - CAMERA_LOOK_HEIGHT)
    CAMERA_PITCH = Math.atan2(CAMERA_HEIGHT - CAMERA_LOOK_HEIGHT, CAMERA_DISTANCE)

    CAMERA_MIN_PITCH = -0.2
    CAMERA_MAX_PITCH = 1.4

    CAMERA_MIN_RADIUS = 6
    CAMERA_MAX_RADIUS = 60

    MOUSE_SENSITIVITY = 0.005
    WHEEL_SENSITIVITY = 0.001

    CAMERA_GROUND_CLEARANCE = 1.5

    # Obstacles between mecha and camera pull it in at once; it eases back out.
    CAMERA_OBSTACLE_MARGIN = 0.8
    CAMERA_RECOVERY = 12
    CAMERA_FOV = 50
    CAMERA_DASH_FOV = 7

    # Camera shake: trauma (0..1) decays per second; offset in metres at full trauma.
    SHAKE_DECAY = 1.6
    SHAKE_OFFSET = 0.6
    SHAKE_FREQUENCY = 18

    # Game hours per real second while time flows (T).
    TIME_SPEED = 0.1

    # Destruction prototype: X blasts what the screen centre aims at, within range;
    # otherwise this far ahead of the mecha.
    BLAST_RANGE = 300
    BLAST_MIN_RANGE = 8
    BLAST_DISTANCE = 22
    BLAST_HEIGHT = 3
    BLAST_RADIUS = 9

    # Developer shortcut: ?blast=x,z sets off a blast there this long after loading.
    TEST_BLAST_DELAY = 1.5

    # Debug menu: barrage size and spacing, and teleport targets [x, z, yaw].
    BARRAGE = 6
    BARRAGE_INTERVAL = 0.25
    BARRAGE_SPREAD = 20

    TELEPORTS = {
        'start' => [ 0, 0, 0 ],
        'structures' => [ 0, 18, 0 ],
        'ruins' => [ 0, 60, 0 ]
    }

    def start()
        @keys = {}

        @camera_yaw = 0
        @camera_offset = 0
        @camera_pitch = CAMERA_PITCH
        @camera_radius = CAMERA_RADIUS
        @camera_focus_y = 0
        @camera_distance = CAMERA_RADIUS
        @trauma = 0
        @shake_time = 0
        @pressed = {}

        @blast_radius = BLAST_RADIUS
        @time_speed = TIME_SPEED
        @pending_blasts = []

        HeightFog.install()

        create_renderer()
        create_scene()
        create_camera()
        create_world()

        @physics = Physics.new(@terrain)
        @destruction = Destruction.new(@scene, @terrain, @physics)

        @scenery.add_colliders(@physics)
        @destruction.attach(@scenery)

        @mecha = Mecha.new

        @collision = lambda { |x, y, z, dx, dz| @physics.resolve_mecha(x, y, z, dx, dz) }

        @mecha.motion.collision = @collision
        @collisions = true
        @mecha.motion.footing = lambda { |x, z, ground| @physics.surface_height(x, z, ground) }

        @scene.add(@mecha.root)

        @time = TimeOfDay.new
        @atmosphere = Atmosphere.new(@renderer, @scene, @camera)

        (@terrain.materials + @scenery.materials + @destruction.materials + Mecha::MATERIALS).each do |material|
            @atmosphere.setup_material(material)
        end

        @post = PostProcessing.new(@renderer, @scene, @camera)
        @debug = DebugOverlay.new(@renderer)
        @effects = Effects.new(@scene)

        @effects.ground = @terrain

        @hud = Hud.new
        @menu = Menu.new(
            lambda { |name, value| menu_action(name, value) },
            lambda { |name, value| menu_setting(name, value) },
            lambda { menu_state() }
        )

        resize_effects()

        @clock = Three::Clock.new()

        listen_to_mouse()
        listen_to_wheel()
        listen_to_keyboard()
        listen_to_resize()

        render()
    end

    def create_renderer()
        # Antialiasing happens in the post-processing target (MSAA).
        @renderer = Three::WebGLRenderer.new({ antialias: false, powerPreference: 'high-performance' })

        @renderer.setPixelRatio([ Window.devicePixelRatio, 2 ].min)
        @renderer.setSize(Window.innerWidth, Window.innerHeight)

        @renderer.toneMapping = Three[:ACESFilmicToneMapping]

        @renderer.shadowMap.enabled = true
        @renderer.shadowMap.type = Three[:PCFSoftShadowMap]

        # Reset once per frame, so the overlay counts every pass.
        @renderer.info.autoReset = false

        Document.body.appendChild(@renderer.domElement)
    end

    def create_scene()
        @scene = Three::Scene.new()
    end

    def create_camera()
        @camera = Three::PerspectiveCamera.new(CAMERA_FOV, Window.innerWidth / Window.innerHeight, 0.1, 5000)

        @camera.position.set(0, CAMERA_HEIGHT, -CAMERA_DISTANCE)
    end

    def create_world()
        @terrain = Terrain.new

        @scene.add(@terrain.mesh)

        @scenery = Scenery.new(@terrain)

        @scenery.meshes.each { |mesh| @scene.add(mesh) }
    end

    def listen_to_mouse()
        dragging = false

        @renderer.domElement.addEventListener('mousedown') do |event|
            dragging = true if Native(event).button == 0
        end

        Window.addEventListener('mouseup') do
            dragging = false
        end

        Window.addEventListener('mousemove') do |event|
            if dragging
                event = Native(event)

                @camera_offset -= event.movementX * MOUSE_SENSITIVITY

                @camera_pitch += event.movementY * MOUSE_SENSITIVITY
                @camera_pitch = @camera_pitch.clamp(CAMERA_MIN_PITCH, CAMERA_MAX_PITCH)
            end
        end
    end

    def listen_to_wheel()
        @renderer.domElement.addEventListener('wheel') do |event|
            @camera_radius *= 1 + Native(event).deltaY * WHEEL_SENSITIVITY
            @camera_radius = @camera_radius.clamp(CAMERA_MIN_RADIUS, CAMERA_MAX_RADIUS)
        end
    end

    def listen_to_keyboard()
        Window.addEventListener('keydown') do |event|
            event = Native(event)

            pressed_once(event) unless event.repeat

            @keys[event.code] = true
        end

        Window.addEventListener('keyup') do |event|
            @keys[Native(event).code] = false
        end
    end

    def listen_to_resize()
        Window.addEventListener('resize') do
            @camera.aspect = Window.innerWidth / Window.innerHeight

            @camera.updateProjectionMatrix()

            @renderer.setSize(Window.innerWidth, Window.innerHeight)

            @post.resize(Window.innerWidth, Window.innerHeight)
            @atmosphere.resize()

            resize_effects()
        end
    end

    def resize_effects()
        @effects.resize(Window.innerHeight * @renderer.getPixelRatio(), CAMERA_FOV)
    end

    def pressed_once(event)
        code = event.code

        if code == 'Escape'
            event.preventDefault()

            @menu.toggle()

            return
        end

        # With the menu open only F3 still works (sliders use the arrow keys).
        return if @menu.open? && code != 'F3'

        if TimeOfDay::PRESETS.key?(code)
            @time.apply_preset(code)
        elsif code == 'KeyT'
            @time.flowing = !@time.flowing
        elsif code == 'F3'
            event.preventDefault()

            @debug.toggle()
        elsif code == 'Space' || code == 'KeyE' || code == 'KeyX'
            event.preventDefault()

            @pressed[code] = true
        end
    end

    def pressed?(*codes)
        codes.any? { |code| @keys[code] }
    end

    def axis(positive, negative)
        (pressed?(*positive) ? 1 : 0) - (pressed?(*negative) ? 1 : 0)
    end

    def update(dt)
        active = !@menu.open?

        forward = active ? axis(%w[KeyW ArrowUp], %w[KeyS ArrowDown]) : 0
        turn = active ? axis(%w[KeyA ArrowLeft], %w[KeyD ArrowRight]) : 0

        run = active && pressed?('ShiftLeft', 'ShiftRight')

        input = {
            forward: forward,
            turn: turn,
            run: run && forward > 0,
            jump: @pressed['Space'],
            dash: @pressed['KeyE']
        }

        blast = @pressed['KeyX']

        test_blast(dt)
        run_barrage(dt)

        @pressed = {}

        events = @mecha.update(dt, input, @terrain)

        handle_events(events)
        boost_effects()

        position = @mecha.position

        @physics.move_mecha(position.x, position.y, position.z)
        @physics.step(dt)

        @destruction.update()

        trigger_blast() if blast

        @time.advance(dt * @time_speed) if @time.flowing

        follow_camera(dt)

        sample = @atmosphere.update(@time, @effects.haze)

        @post.apply(sample)
        @effects.update(dt, sample)

        @hud.update(dt, hud_state())
        @menu.update(dt)
    end

    def hud_state()
        motion = @mecha.motion

        status = if motion.land_lag > 0 then 'impact'
            elsif motion.airborne then 'airborne'
            elsif motion.dash_amount > 0.1 then 'boost'
            elsif motion.velocity.abs > Locomotion::WALK_SPEED + 0.3 then 'run'
            elsif motion.velocity.abs > 0.3 then 'walk'
            else 'standby'
        end

        {
            status: status,
            armor: 100,
            boost: 1 - motion.dash_cooldown / Locomotion::DASH_COOLDOWN,
            speed: motion.velocity,
            altitude: [ motion.y - @terrain.height_at(motion.x, motion.z), 0 ].max,
            hour: @time.hour,
            cloudiness: @time.cloudiness,
            haze: @effects.haze,
            fires: @effects.fire_count,
            craters: @destruction.craters.count
        }
    end

    def menu_action(name, value)
        case name
        when 'preset' then @time.apply_preset(value)
        when 'blast_aim' then trigger_blast()
        when 'blast_ahead' then trigger_blast(ahead_point())
        when 'barrage' then queue_barrage()
        when 'ignite'
            center = aim_point()

            @effects.ignite([ center[0], nil, center[2] ], 40)
        when 'extinguish' then @effects.extinguish()
        when 'teleport'
            x, z, yaw = TELEPORTS[value]

            @mecha.motion.teleport(x, z, yaw)
        end
    end

    def menu_setting(name, value)
        case name
        when 'hour' then @time.hour = value
        when 'cloudiness' then @time.cloudiness = value
        when 'flowing' then @time.flowing = value
        when 'time_speed' then @time_speed = value
        when 'blast_radius' then @blast_radius = value
        when 'spreading' then @effects.spreading = value
        when 'collisions'
            @collisions = value

            @mecha.motion.collision = value ? @collision : nil
        when 'bloom' then @post.enable(:bloom, value)
        when 'ambient_occlusion' then @post.enable(:ambient_occlusion, value)
        when 'lens' then @post.enable(:lens, value)
        when 'hud' then @hud.visible = value
        when 'overlay' then @debug.toggle() if value != @debug.visible
        when 'scale'
            @post.pixel_ratio = value

            resize_effects()
        end
    end

    def menu_state()
        {
            hour: @time.hour,
            cloudiness: @time.cloudiness,
            flowing: @time.flowing,
            time_speed: @time_speed,
            blast_radius: @blast_radius,
            spreading: @effects.spreading,
            collisions: @collisions,
            bloom: @post.enabled?(:bloom),
            ambient_occlusion: @post.enabled?(:ambient_occlusion),
            lens: @post.enabled?(:lens),
            hud: @hud.visible,
            overlay: @debug.visible,
            scale: @renderer.getPixelRatio()
        }
    end

    # Several blasts in quick succession around the aim point.
    def queue_barrage()
        center = aim_point()

        BARRAGE.times do |index|
            angle = rand * Math::PI * 2
            distance = rand * BARRAGE_SPREAD

            x = center[0] + Math.cos(angle) * distance
            z = center[2] + Math.sin(angle) * distance

            @pending_blasts << { delay: index * BARRAGE_INTERVAL, center: [ x, @terrain.height_at(x, z) + BLAST_HEIGHT, z ] }
        end
    end

    def run_barrage(dt)
        return if @pending_blasts.empty?

        @pending_blasts.each { |blast| blast[:delay] -= dt }

        due = @pending_blasts.select { |blast| blast[:delay] <= 0 }

        @pending_blasts -= due

        due.each { |blast| trigger_blast(blast[:center]) }
    end

    def handle_events(events)
        motion = @mecha.motion

        events.each do |event|
            case event[0]
            when :footstep
                @effects.footstep(event[1], event[2], event[3], event[4])

                add_trauma(0.06 + 0.1 * event[4])
            when :land
                @effects.landing(motion.x, motion.y, motion.z, event[1])

                add_trauma(0.35 * event[1])
            when :jump
                @effects.jump(motion.feet)

                add_trauma(0.15)
            when :dash
                add_trauma(0.2)
            when :bump
                @effects.landing(motion.x + motion.forward_x * 2, motion.y, motion.z + motion.forward_z * 2, 0.5 * event[1])

                add_trauma(0.45 * event[1])

                @hud.alert('IMPACT', '衝撃', 'orange')
            end
        end
    end

    # Exhaust from the back while dashing, skid dust from the feet.
    def boost_effects()
        motion = @mecha.motion

        amount = motion.dash_amount

        return if amount < 0.05

        direction = [ -motion.forward_x * motion.dash_direction, -0.25, -motion.forward_z * motion.dash_direction ]

        @mecha.nozzles.each { |nozzle| @effects.thrust(nozzle, direction, amount) }

        motion.feet.each { |foot| @effects.skid(foot[:x], foot[:y], foot[:z], amount) } unless motion.airborne
    end

    def test_blast(dt)
        return if @test_blast == false

        @test_blast ||= begin
            match = Window.location.search.match(/blast=(-?[\d.]+),(-?[\d.]+)/)

            match ? { x: match[1].to_f, z: match[2].to_f, delay: TEST_BLAST_DELAY } : false
        end

        return unless @test_blast

        @test_blast[:delay] -= dt

        return if @test_blast[:delay] > 0

        x = @test_blast[:x]
        z = @test_blast[:z]

        @test_blast = false

        trigger_blast([ x, @terrain.height_at(x, z) + BLAST_HEIGHT, z ])
    end

    def trigger_blast(center = aim_point())
        @destruction.blast(center, @blast_radius)
        @effects.explosion(center, @blast_radius)

        @hud.alert('DETONATION', '爆発', 'red')

        crater = @destruction.last_crater

        @effects.crater(crater[0], crater[1], crater[2]) if crater

        position = @mecha.position

        distance = Math.hypot(center[0] - position.x, center[2] - position.z)

        add_trauma(0.9 * [ 1 - distance / 80, 0.15 ].max)
    end

    # What the screen centre looks at (structures, rocks, ground; not the mecha).
    # Falls back to a point ahead of the mecha when the ray hits nothing.
    def aim_point()
        @raycaster ||= Three::Raycaster.new()

        @raycaster.far = BLAST_RANGE
        @raycaster.setFromCamera(Three::Vector2.new(0, 0), @camera)

        hits = @raycaster.intersectObjects(@destruction.aim_meshes + [ @terrain.mesh ] + @scenery.meshes, false)

        hit = hits.find { |candidate| candidate.distance > BLAST_MIN_RANGE }

        if hit
            point = hit.point
            direction = @raycaster.ray.direction

            # Step back out of the surface, so the blast sits in front of it.
            return [ point.x - direction.x * 1.5, point.y - direction.y * 1.5 + 1, point.z - direction.z * 1.5 ]
        end

        ahead_point()
    end

    def ahead_point()
        motion = @mecha.motion

        x = motion.x + motion.forward_x * BLAST_DISTANCE
        z = motion.z + motion.forward_z * BLAST_DISTANCE

        [ x, @terrain.height_at(x, z) + BLAST_HEIGHT, z ]
    end

    def add_trauma(amount)
        @trauma = [ @trauma + amount, 1 ].min
    end

    def follow_camera(dt)
        @camera_yaw += (@mecha.yaw - @camera_yaw) * [dt * 4, 1].min

        position = @mecha.position

        yaw = @camera_yaw + @camera_offset

        horizontal = Math.cos(@camera_pitch) * @camera_radius

        # The camera follows height changes with a lag, so jumps and landings feel heavy.
        @camera_focus_y += (position.y - @camera_focus_y) * [ dt * 5, 1 ].min

        look_y = @camera_focus_y + CAMERA_LOOK_HEIGHT

        x = position.x - Math.sin(yaw) * horizontal
        z = position.z - Math.cos(yaw) * horizontal
        y = look_y + Math.sin(@camera_pitch) * @camera_radius

        x, y, z = avoid_obstacles(dt, [ position.x, look_y, position.z ], [ x, y, z ])

        ground = @terrain.height_at(x, z) + CAMERA_GROUND_CLEARANCE

        @camera.position.set(x, [ y, ground ].max, z)

        @camera.lookAt(position.x, look_y, position.z)

        shake(dt)
        kick_fov(dt)
    end

    # Keeps rocks, ruins and structures from coming between the camera and the mecha.
    def avoid_obstacles(dt, target, desired)
        full = @camera_radius
        free = [ @physics.clearance(target, desired) - CAMERA_OBSTACLE_MARGIN, CAMERA_MIN_RADIUS * 0.5 ].max

        if free < @camera_distance
            @camera_distance = free
        else
            @camera_distance = [ @camera_distance + CAMERA_RECOVERY * dt, free, full ].min
        end

        t = full > 0 ? @camera_distance / full : 1

        [ 0, 1, 2 ].map { |i| target[i] + (desired[i] - target[i]) * t }
    end

    def shake(dt)
        @trauma = [ @trauma - SHAKE_DECAY * dt, 0 ].max
        @shake_time += dt

        return if @trauma <= 0

        amount = @trauma * @trauma * SHAKE_OFFSET
        time = @shake_time * SHAKE_FREQUENCY

        @camera.position.x += Noise.value(time, 1.3) * amount
        @camera.position.y += Noise.value(time, 7.1) * amount
        @camera.position.z += Noise.value(time, 3.7) * amount * 0.5
    end

    def kick_fov(dt)
        target = CAMERA_FOV + CAMERA_DASH_FOV * @mecha.motion.dash_amount

        return if (@camera.fov - target).abs < 0.01

        @camera.fov += (target - @camera.fov) * [ dt * 8, 1 ].min

        @camera.updateProjectionMatrix()
    end

    def render()
        Window.requestAnimationFrame do
            render
        end

        delta = @clock.getDelta()
        dt = [delta, 0.1].min

        @renderer.info.reset()

        update(dt)

        @post.render(dt)

        @debug.update(delta, @time, [
            "detriti #{@destruction.debris_count}   intatti #{@destruction.intact_count}   fuochi #{@effects.fire_count}   foschia #{(@effects.haze * 100).round}%",
            "posizione #{@mecha.position.x.round(1)}, #{@mecha.position.z.round(1)}   crateri #{@destruction.craters.count}"
        ])
    end
end

# Physics is WebAssembly and initialises asynchronously.
%x{ window.physicsReady.then(function() { #{Game.new.start} }) }
