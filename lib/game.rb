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

    # Game hours per real second while time flows (T).
    TIME_SPEED = 0.1

    def start()
        @keys = {}

        @camera_yaw = 0
        @camera_offset = 0
        @camera_pitch = CAMERA_PITCH
        @camera_radius = CAMERA_RADIUS

        HeightFog.install()

        create_renderer()
        create_scene()
        create_camera()
        create_world()

        @mecha = Mecha.new

        @scene.add(@mecha.root)

        @time = TimeOfDay.new
        @atmosphere = Atmosphere.new(@renderer, @scene, @camera)

        (@terrain.materials + @scenery.materials).each do |material|
            @atmosphere.setup_material(material)
        end

        @post = PostProcessing.new(@renderer, @scene, @camera)
        @debug = DebugOverlay.new(@renderer)

        load_model()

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
        @camera = Three::PerspectiveCamera.new(50, Window.innerWidth / Window.innerHeight, 0.1, 5000)

        @camera.position.set(0, CAMERA_HEIGHT, -CAMERA_DISTANCE)
    end

    def create_world()
        @terrain = Terrain.new

        @scene.add(@terrain.mesh)

        @scenery = Scenery.new(@terrain)

        @scenery.meshes.each { |mesh| @scene.add(mesh) }
    end

    def load_model()
        loading = Document.getElementById('loading')

        on_load = proc do |gltf|
            skin_loader = Three::FileLoader.new()

            skin_loader.setResponseType('arraybuffer')

            skin_loader.load('/assets/mecha/mecha.skin', proc { |skin|
                @mecha.load(Native(gltf).scene, skin)

                @mecha.materials.each { |material| @atmosphere.setup_material(material) }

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
        end
    end

    def pressed_once(event)
        code = event.code

        if TimeOfDay::PRESETS.key?(code)
            @time.apply_preset(code)
        elsif code == 'KeyT'
            @time.flowing = !@time.flowing
        elsif code == 'F3'
            event.preventDefault()

            @debug.toggle()
        end
    end

    def pressed?(*codes)
        codes.any? { |code| @keys[code] }
    end

    def axis(positive, negative)
        (pressed?(*positive) ? 1 : 0) - (pressed?(*negative) ? 1 : 0)
    end

    def update(dt)
        forward = axis(%w[KeyW ArrowUp], %w[KeyS ArrowDown])
        turn = axis(%w[KeyA ArrowLeft], %w[KeyD ArrowRight])

        run = pressed?('ShiftLeft', 'ShiftRight')

        forward *= 0.5 if forward < 0

        @mecha.update(dt, forward, turn, run && forward > 0)

        position = @mecha.position

        position.y = @terrain.height_at(position.x, position.z)

        @time.advance(dt * TIME_SPEED) if @time.flowing

        follow_camera(dt)

        @post.apply(@atmosphere.update(@time))
    end

    def follow_camera(dt)
        @camera_yaw += (@mecha.yaw - @camera_yaw) * [dt * 4, 1].min

        position = @mecha.position

        yaw = @camera_yaw + @camera_offset

        horizontal = Math.cos(@camera_pitch) * @camera_radius

        look_y = position.y + CAMERA_LOOK_HEIGHT

        x = position.x - Math.sin(yaw) * horizontal
        z = position.z - Math.cos(yaw) * horizontal

        ground = @terrain.height_at(x, z) + CAMERA_GROUND_CLEARANCE

        @camera.position.set(x, [look_y + Math.sin(@camera_pitch) * @camera_radius, ground].max, z)

        @camera.lookAt(position.x, look_y, position.z)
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

        @debug.update(delta, @time)
    end
end

Game.new.start
