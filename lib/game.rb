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
require_relative 'input'
require_relative 'arena'
require_relative 'mecha'
require_relative 'model_mecha'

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

    # Lock-on: how fast the camera swings towards the target, how far it slides over
    # the shoulder, and how far towards the target it aims (0 player, 1 target).
    LOCK_CAMERA_RATE = 6
    LOCK_SHOULDER = 5.5
    LOCK_FRAMING = 0.4

    # Hitstop: simulation slows to this fraction for the duration.
    HITSTOP_SCALE = 0.05

    # Debug keys that can't be remapped (presets 1-4, time flow, telemetry, menu).
    DEBUG_KEYS = %w[Escape F3 KeyT Digit1 Digit2 Digit3 Digit4]

    def start()
        @input = Input.new
        @hitstop = 0

        @camera_yaw = 0
        @camera_pitch = CAMERA_PITCH
        @camera_radius = CAMERA_RADIUS
        @camera_focus_y = 0
        @camera_distance = CAMERA_RADIUS
        @trauma = 0
        @shake_time = 0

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

        @mecha = ModelMecha.new

        @collision = lambda { |x, y, z, dx, dz| @physics.resolve_mecha(x, y, z, dx, dz) }

        @mecha.motion.collision = @collision
        @collisions = true
        @footing = lambda { |x, z, ground| @physics.surface_height(x, z, ground) }

        @mecha.motion.footing = @footing

        @scene.add(@mecha.root)

        spawn = Arena::RIVAL_SPAWN

        @rival_mecha = Mecha.new(spawn[0], spawn[1], spawn[2], Mecha.sparring_palette)

        @rival_mecha.motion.collision = @collision
        @rival_mecha.motion.footing = @footing

        @scene.add(@rival_mecha.root)

        @arena = Arena.new(@mecha, @rival_mecha)

        @time = TimeOfDay.new
        @atmosphere = Atmosphere.new(@renderer, @scene, @camera)

        (@terrain.materials + @scenery.materials + @destruction.materials + Mecha::MATERIALS + @rival_mecha.materials).each do |material|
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
            lambda { menu_state() },
            @input,
            lambda { capture_mouse() }
        )

        resize_effects()

        load_model()

        @clock = Three::Clock.new()

        listen_to_mouse()
        listen_to_wheel()
        listen_to_keyboard()
        listen_to_resize()

        render()
    end

    def load_model()
        loading = Document.getElementById('loading')

        on_load = proc do |gltf|
            skin_loader = Three::FileLoader.new()

            skin_loader.setResponseType('arraybuffer')

            skin_loader.load('/assets/mecha/mecha.skin', proc { |skin|
                @mecha.load(Native(gltf).scene, skin)

                @mecha.model_materials.each { |material| @atmosphere.setup_material(material) }

                loading.remove()
            })
        end

        on_progress = proc do |event|
            event = Native(event)

            if event.total > 0
                loading.textContent = "Caricamento modello… #{(event.loaded * 100 / event.total).floor}%"
            end
        end

        Three::GLTFLoader.new().load('/assets/mecha/mecha.glb', on_load, on_progress)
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

    # Click the game to capture the mouse (mouse look); Esc releases it and opens
    # the menu. Without capture, dragging with the left button turns the camera.
    def listen_to_mouse()
        canvas = @renderer.domElement
        dragging = false

        Window.addEventListener('contextmenu') { |event| Native(event).preventDefault() }

        Window.addEventListener('mousedown') do |event|
            event = Native(event)
            code = "Mouse#{event.button}"

            if @menu.capturing?
                event.preventDefault()

                @menu.capture(code)
            elsif !@menu.open?
                event.preventDefault() if event.button == 1

                if captured?
                    @input.down(code)
                elsif `#{event.target.to_n} === #{canvas.to_n}`
                    dragging = event.button == 0

                    capture_mouse()
                end
            end
        end

        Window.addEventListener('mouseup') do |event|
            dragging = false

            @input.up("Mouse#{Native(event).button}")
        end

        Window.addEventListener('mousemove') do |event|
            event = Native(event)

            if captured?
                @input.look(event.movementX, event.movementY)
            elsif dragging
                @camera_yaw -= event.movementX * MOUSE_SENSITIVITY

                @camera_pitch += event.movementY * MOUSE_SENSITIVITY
                @camera_pitch = @camera_pitch.clamp(CAMERA_MIN_PITCH, CAMERA_MAX_PITCH)
            end
        end

        Document.addEventListener('pointerlockchange') do
            unless captured?
                @input.release_all()

                @menu.toggle() unless @menu.open?
            end
        end
    end

    def captured?
        `document.pointerLockElement != null`
    end

    def capture_mouse()
        canvas = @renderer.domElement.to_n

        %x{
            try {
                var request = #{canvas}.requestPointerLock();

                if (request && request.catch) request.catch(function() {});
            } catch (error) {}
        }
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
            code = event.code

            if @menu.capturing?
                event.preventDefault()

                @menu.capture(code)
            else
                debug_key(event) unless event.repeat

                if !@menu.open? && @input.bound?(code)
                    event.preventDefault()

                    @input.down(code)
                end
            end
        end

        Window.addEventListener('keyup') do |event|
            @input.up(Native(event).code)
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

    def debug_key(event)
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
        end
    end

    # Camera-relative movement and press flags from the action map.
    def controls()
        input = @input
        active = !@menu.open?

        axis = lambda { |positive, negative| active ? (input.held?(positive) ? 1 : 0) - (input.held?(negative) ? 1 : 0) : 0 }

        forward = axis.call('move_forward', 'move_back')
        right = axis.call('move_right', 'move_left')

        yaw = @camera_yaw

        x = Math.sin(yaw) * forward - Math.cos(yaw) * right
        z = Math.cos(yaw) * forward + Math.sin(yaw) * right

        length = Math.hypot(x, z)

        if length > 1
            x /= length
            z /= length
        end

        press = lambda { |action| active && input.pressed?(action) }

        {
            move: [ x, z ],
            run: active && input.held?('run'),
            jump: press.call('jump'),
            dash: press.call('dash'),
            dodge: press.call('dodge'),
            light: press.call('light_attack'),
            heavy: press.call('heavy_attack'),
            parry: press.call('parry'),
            lock: press.call('lock_on'),
            blast: press.call('blast')
        }
    end

    def update(dt)
        # Hitstop: the fight freezes for a moment on hits and parries.
        sim = @hitstop > 0 ? dt * HITSTOP_SCALE : dt

        @hitstop = [ @hitstop - dt, 0 ].max

        input = controls()

        look()

        @arena.toggle_lock(@camera_yaw) if input[:lock]

        test_blast(dt)
        run_barrage(dt)

        result = @arena.update(sim, input, @terrain)

        handle_events(result[:player], @mecha.motion)
        handle_events(result[:rival], @rival_mecha.motion)
        handle_feedback(result[:feedback])
        boost_effects()

        position = @mecha.position

        @physics.move_mecha(position.x, position.y, position.z)
        @physics.step(sim)

        @destruction.update()

        trigger_blast() if input[:blast]

        @time.advance(dt * @time_speed) if @time.flowing

        follow_camera(dt)

        sample = @atmosphere.update(@time, @effects.haze)

        @post.apply(sample)
        @effects.update(dt, sample)

        @hud.update(dt, hud_state())
        @menu.update(dt)

        @input.end_frame()
    end

    # Mouse look while captured; while locked on, the camera swings to the target.
    def look()
        dx, dy = @input.look_delta

        target = @arena.target_yaw

        if target
            difference = Duel.angle(target - @camera_yaw)

            @camera_yaw += difference * [ LOCK_CAMERA_RATE * 0.016, 1 ].min
        else
            @camera_yaw -= dx
        end

        @camera_pitch = (@camera_pitch + dy).clamp(CAMERA_MIN_PITCH, CAMERA_MAX_PITCH)
    end

    def handle_feedback(feedback)
        feedback.each do |event|
            kind = event[0]
            player = @arena.player

            case kind
            when :swing
                combatant, move = event[1], event[2]

                next if combatant.equal?(player)

                combatant[:mecha].flare(move[:heavy] ? 1 : 0.5)

                @hud.alert('WARNING', '危', 'red') if move[:heavy] && @arena.lock
            when :hit
                attacker, defender, contact, move = event[1], event[2], event[3], event[4]

                @effects.clash(contact, move[:heavy] ? 1 : 0.6)

                @hitstop = move[:heavy] ? 0.12 : 0.07

                add_trauma(move[:heavy] ? 0.45 : 0.25)

                if defender.equal?(player)
                    @hud.alert('HIT', '被弾', 'red')
                elsif defender[:fighter].state == :stagger
                    @hud.alert('POSTURE BREAK', '体勢崩し', 'orange')
                end
            when :parry
                attacker, defender, contact = event[1], event[2], event[3]

                @effects.clash(contact, 1, true)

                @hitstop = 0.15

                add_trauma(0.35)

                if attacker[:fighter].state == :stagger
                    @hud.alert('POSTURE BREAK', '体勢崩し', 'orange')
                elsif defender.equal?(player)
                    @hud.alert('PARRY', '弾き', 'orange')
                end
            when :evade
                defender, contact = event[2], event[3]

                @effects.evade(contact)

                @hud.alert('EVADE', '回避', 'orange') if defender.equal?(player)
            when :destroyed
                motion = event[1][:mecha].motion

                @effects.explosion([ motion.x, motion.y + 5, motion.z ], 5)

                add_trauma(0.5)

                @hud.alert('DESTROYED', '撃破', 'red')
            when :down
                @hud.alert('SYSTEM DOWN', '機能停止', 'red')
            end
        end
    end

    def hud_state()
        motion = @mecha.motion
        fighter = @arena.player[:fighter]

        status = case fighter.state
            when :attack then 'attack'
            when :parry then 'parry'
            when :dodge then 'evade'
            when :hitstun, :recoil, :stagger, :down then 'impact'
            else
                if motion.land_lag > 0 then 'impact'
                elsif motion.airborne then 'airborne'
                elsif motion.dash_amount > 0.1 then 'boost'
                elsif motion.speed > 0.3 then 'move'
                else 'standby'
                end
        end

        {
            status: status,
            armor: fighter.integrity * 100 / fighter.max_integrity,
            posture: fighter.posture / Fighter::POSTURE_MAX,
            target: target_state(),
            boost: 1 - motion.dash_cooldown / Locomotion::DASH_COOLDOWN,
            speed: motion.speed,
            altitude: [ motion.y - @terrain.height_at(motion.x, motion.z), 0 ].max,
            hour: @time.hour,
            cloudiness: @time.cloudiness,
            haze: @effects.haze,
            fires: @effects.fire_count,
            craters: @destruction.craters.count
        }
    end

    # The locked target for the HUD: name, bars and screen position of its marker.
    def target_state()
        target = @arena.lock

        return nil unless target

        motion = target[:mecha].motion
        fighter = target[:fighter]

        point = Three::Vector3.new(motion.x, motion.y + 6.5, motion.z)

        point.project(@camera)

        screen = point.z < 1 ? [ (point.x + 1) / 2 * Window.innerWidth, (1 - point.y) / 2 * Window.innerHeight ] : nil

        {
            name: target[:name],
            integrity: fighter.integrity / fighter.max_integrity,
            posture: fighter.posture / Fighter::POSTURE_MAX,
            staggered: fighter.state == :stagger,
            state: fighter.state == :attack ? "attack:#{fighter.phase}:#{fighter.move[:heavy] ? 'heavy' : 'light'}" : fighter.state.to_s,
            screen: screen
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

            @camera_yaw = yaw
        when 'reset_controls' then @input.reset()
        when 'sparring_reset' then @arena.reset_rival()
        when 'restore' then @arena.restore_player()
        when 'break_posture' then @arena.rival[:fighter].break_posture()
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
        when 'sensitivity' then @input.sensitivity = value
        when 'invert_y' then @input.invert_y = value
        when 'aggressive' then @arena.ai.aggressive = value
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
            scale: @renderer.getPixelRatio(),
            sensitivity: @input.sensitivity,
            invert_y: @input.invert_y,
            aggressive: @arena.ai.aggressive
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

    def handle_events(events, motion)
        player = motion.equal?(@mecha.motion)

        events.each do |event|
            case event[0]
            when :footstep
                @effects.footstep(event[1], event[2], event[3], event[4])

                add_trauma(0.06 + 0.1 * event[4]) if player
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

                next unless player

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

        length = [ Math.hypot(motion.impulse_x, motion.impulse_z), 0.001 ].max

        direction = [ -motion.impulse_x / length, -0.25, -motion.impulse_z / length ]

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

    # The camera yaw is free (mouse look, drag, or lock-on); it orbits the mecha.
    # Locked on, it aims between the two frames and slides over the right shoulder.
    def follow_camera(dt)
        player = @mecha.position
        lock = @arena.lock ? @arena.lock[:mecha].motion : nil

        @camera_framing = (@camera_framing || 0) + ((lock ? LOCK_FRAMING : 0) - (@camera_framing || 0)) * [ dt * 4, 1 ].min

        if lock
            @camera_lock_x = lock.x
            @camera_lock_z = lock.z
        end

        yaw = @camera_yaw
        towards = @camera_framing
        shoulder = LOCK_SHOULDER * towards / LOCK_FRAMING

        # Focus point: the mecha, pulled towards the target and over the shoulder (camera right).
        focus_x = player.x + ((@camera_lock_x || player.x) - player.x) * towards - Math.cos(yaw) * shoulder
        focus_z = player.z + ((@camera_lock_z || player.z) - player.z) * towards + Math.sin(yaw) * shoulder

        horizontal = Math.cos(@camera_pitch) * @camera_radius

        # The camera follows height changes with a lag, so jumps and landings feel heavy.
        @camera_focus_y += (player.y - @camera_focus_y) * [ dt * 5, 1 ].min

        look_y = @camera_focus_y + CAMERA_LOOK_HEIGHT

        x = focus_x - Math.sin(yaw) * horizontal
        z = focus_z - Math.cos(yaw) * horizontal
        y = look_y + Math.sin(@camera_pitch) * @camera_radius

        x, y, z = avoid_obstacles(dt, [ focus_x, look_y, focus_z ], [ x, y, z ])

        ground = @terrain.height_at(x, z) + CAMERA_GROUND_CLEARANCE

        @camera.position.set(x, [ y, ground ].max, z)

        @camera.lookAt(focus_x, look_y, focus_z)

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
            "posizione #{@mecha.position.x.round(1)}, #{@mecha.position.z.round(1)}   crateri #{@destruction.craters.count}",
            @arena.debug_line
        ])
    end
end

# Physics is WebAssembly and initialises asynchronously.
%x{ window.physicsReady.then(function() { #{Game.new.start} }) }
