require 'opal'

require 'lib/js/three'
require 'lib/js/window'
require 'lib/js/console'
require 'lib/js/document'

require_relative 'enemy'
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

    ENEMY_COLOR = [3, 0.45, 0.6]
    ENEMY_DISTANCE = 30

    MINIMUM_DISTANCE = 4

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
        @sun.shadow.normalBias = 0.05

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
            create_mechas(Native(gltf))

            loading.remove()
        end

        on_progress = proc do |event|
            event = Native(event)

            if event.total > 0
                loading.textContent = "Caricamento modello… #{(event.loaded * 100 / event.total).floor}%"
            end
        end

        Three::GLTFLoader.new().load('/assets/mecha/mecha.glb', on_load, on_progress)
    end

    def create_mechas(gltf)
        enemy_model = $$[:THREE].cloneSkeleton(gltf.scene)

        each_mesh(gltf.scene) do |mesh|
            mesh.castShadow = true
            mesh.receiveShadow = true
            mesh.frustumCulled = false
        end

        each_mesh(enemy_model) do |mesh|
            mesh.castShadow = true
            mesh.receiveShadow = true
            mesh.frustumCulled = false

            mesh.material = mesh.material.clone()
            mesh.material.color.setRGB(*ENEMY_COLOR)
        end

        @player = Mecha.new(gltf.scene, gltf.animations)
        @opponent = Mecha.new(enemy_model, gltf.animations)

        @opponent.position.z = ENEMY_DISTANCE
        @opponent.root.rotation.y = Math::PI

        @enemy = Enemy.new(@opponent)

        @scene.add(@player.root)
        @scene.add(@opponent.root)
    end

    def each_mesh(model)
        model.traverse do |object|
            object = Native(object)

            yield object if object.isMesh
        end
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

        boost = forward > 0 && pressed?('ShiftLeft', 'ShiftRight')

        forward *= 0.5 if forward < 0

        @player.update(dt, forward: forward, turn: turn, boost: boost, attack: pressed?('Space'))
        @enemy.update(dt, @player)

        @player.strike(@opponent)
        @opponent.strike(@player)

        keep_apart()

        follow_camera(dt)
        follow_sun()
    end

    def keep_apart()
        distance = @player.distance_to(@opponent)

        return if distance == 0 || distance >= MINIMUM_DISTANCE || @player.defeated? || @opponent.defeated?

        push = (MINIMUM_DISTANCE - distance) / distance / 2

        x = (@opponent.position.x - @player.position.x) * push
        z = (@opponent.position.z - @player.position.z) * push

        @player.position.x -= x
        @player.position.z -= z

        @opponent.position.x += x
        @opponent.position.z += z
    end

    def follow_camera(dt)
        @camera_yaw += (@player.yaw - @camera_yaw) * [dt * 4, 1].min

        position = @player.position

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
        position = @player.position

        @sun.position.set(position.x - 12, 30, position.z - 18)
        @sun.target.position.set(position.x, 0, position.z)
    end

    def render()
        Window.requestAnimationFrame do
            render
        end

        dt = [@clock.getDelta(), 0.1].min

        update(dt) if @player

        @renderer.render(@scene, @camera)
    end
end

Game.new.start
