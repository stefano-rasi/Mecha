require 'opal'

require 'lib/js/three'
require 'lib/js/window'
require 'lib/js/console'
require 'lib/js/document'

require_relative 'mecha'

class Game
    SKY_COLOR = Three::Color.new('hsl(210, 40%, 75%)')
    GROUND_COLOR = Three::Color.new('hsl(0, 0%, 50%)')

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

    def start()
        @keys = {}

        @camera_yaw = 0
        @camera_offset = 0
        @camera_pitch = CAMERA_PITCH
        @camera_radius = CAMERA_RADIUS

        create_renderer()
        create_scene()
        create_camera()
        create_lights()
        create_ground()

        @mecha = Mecha.new

        @scene.add(@mecha.root)

        load_model()

        @clock = Three::Clock.new()

        listen_to_mouse()
        listen_to_wheel()
        listen_to_keyboard()
        listen_to_resize()

        render()
    end

    def create_renderer()
        @renderer = Three::WebGLRenderer.new({ antialias: true })

        @renderer.setPixelRatio(Window.devicePixelRatio)
        @renderer.setSize(Window.innerWidth, Window.innerHeight)

        @renderer.shadowMap.enabled = true

        Document.body.appendChild(@renderer.domElement)
    end

    def create_scene()
        @scene = Three::Scene.new()

        @scene.background = SKY_COLOR
        @scene.fog = Three::Fog.new(SKY_COLOR, 60, 220)
    end

    def create_camera()
        @camera = Three::PerspectiveCamera.new(50, Window.innerWidth / Window.innerHeight, 0.1, 1000)

        @camera.position.set(0, CAMERA_HEIGHT, -CAMERA_DISTANCE)
    end

    def create_lights()
        @scene.add(Three::HemisphereLight.new('white', GROUND_COLOR, 1.2))

        @sun = Three::DirectionalLight.new('white', 2.5)

        @sun.castShadow = true

        @sun.shadow.mapSize.set(2048, 2048)

        shadow_camera = @sun.shadow.camera

        shadow_camera.left = -20
        shadow_camera.right = 20
        shadow_camera.top = 20
        shadow_camera.bottom = -20

        @scene.add(@sun)
        @scene.add(@sun.target)
    end

    def create_ground()
        ground = Three::Mesh.new(
            Three::PlaneGeometry.new(1000, 1000),
            Three::MeshStandardMaterial.new({ color: GROUND_COLOR, roughness: 1 })
        )

        ground.rotation.x = -Math::PI / 2
        ground.receiveShadow = true

        @scene.add(ground)

        grid = Three::GridHelper.new(1000, 200, 'hsl(0, 0%, 38%)', 'hsl(0, 0%, 42%)')

        grid.position.y = 0.01

        @scene.add(grid)
    end

    def load_model()
        loading = Document.getElementById('loading')

        on_load = proc do |gltf|
            skin_loader = Three::FileLoader.new()

            skin_loader.setResponseType('arraybuffer')

            skin_loader.load('/assets/mecha/mecha.skin', proc { |skin|
                @mecha.load(Native(gltf).scene, skin)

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
            @keys[Native(event).code] = true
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

        follow_camera(dt)
        follow_sun()
    end

    def follow_camera(dt)
        @camera_yaw += (@mecha.yaw - @camera_yaw) * [dt * 4, 1].min

        position = @mecha.position

        yaw = @camera_yaw + @camera_offset

        horizontal = Math.cos(@camera_pitch) * @camera_radius

        look_y = position.y + CAMERA_LOOK_HEIGHT

        @camera.position.set(
            position.x - Math.sin(yaw) * horizontal,
            [look_y + Math.sin(@camera_pitch) * @camera_radius, 0.5].max,
            position.z - Math.cos(yaw) * horizontal
        )

        @camera.lookAt(position.x, look_y, position.z)
    end

    def follow_sun()
        position = @mecha.position

        @sun.position.set(position.x - 12, 30, position.z - 18)
        @sun.target.position.set(position.x, 0, position.z)
    end

    def render()
        Window.requestAnimationFrame do
            render
        end

        update([@clock.getDelta(), 0.1].min)

        @renderer.render(@scene, @camera)
    end
end

Game.new.start
