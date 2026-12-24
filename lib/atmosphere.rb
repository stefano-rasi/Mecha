require 'opal'

require 'lib/js/three'

require_relative 'noise'

# Sky, stars, moon, sun/moon light with cascaded shadows, ambient light,
# fog and image-based lighting, all driven by a TimeOfDay sample.
class Atmosphere
    SKY_SIZE = 3000
    STAR_RADIUS = 1400
    STAR_COUNT = 1800
    MOON_DISTANCE = 1300
    SHADOW_DISTANCE = 350

    # Rebuild the environment map when the hour moves this much.
    ENVIRONMENT_STEP = 0.1

    # Battle haze (0..1) thickens the fog and pulls it towards a darker smoke tint.
    HAZE_DENSITY = 1.8
    HAZE_TINT = [ 0.85, 0.78, 0.72 ]

    def initialize(renderer, scene, camera)
        @renderer = renderer
        @scene = scene
        @camera = camera

        create_sky()
        create_stars()
        create_moon()
        create_lights()
        create_environment()

        @scene.fog = Three::FogExp2.new('white', 0.001)
    end

    # Every lit material must go through here before its first render.
    def setup_material(material)
        @csm.setupMaterial(material)
    end

    def resize()
        @csm.updateFrustums()
    end

    def update(time, haze = 0)
        sample = time.sample()

        sample[:fog_density] *= 1 + HAZE_DENSITY * haze
        fog = sample[:fog_color]
        luma = fog[0] * 0.2126 + fog[1] * 0.7152 + fog[2] * 0.0722

        sample[:fog_color] = Noise.mix(fog, HAZE_TINT.map { |value| value * luma }, 0.5 * haze)

        position = @camera.position

        @sky.position.copy(position)
        @stars.position.copy(position)

        update_sky(sample)
        update_moon(sample, position)
        update_lights(sample)
        update_fog(sample)
        refresh_environment(time)

        @csm.update()

        sample
    end

    private

    def create_sky()
        @sky = Three::Sky.new()

        @sky.scale.setScalar(SKY_SIZE)

        @sky_uniforms = @sky.material.uniforms

        @scene.add(@sky)
    end

    def create_stars()
        random = SeededRandom.new(42)

        positions = []

        while positions.length < STAR_COUNT * 3
            y = random.range(-0.15, 1)
            angle = random.range(0, Math::PI * 2)
            radius = Math.sqrt(1 - y * y)

            positions.push(Math.cos(angle) * radius * STAR_RADIUS, y * STAR_RADIUS, Math.sin(angle) * radius * STAR_RADIUS)
        end

        geometry = Three::BufferGeometry.new()

        geometry.setAttribute('position', Three::Float32BufferAttribute.new(positions, 3))

        material = Three::PointsMaterial.new({
            color: 'white', size: 1.6, sizeAttenuation: false,
            transparent: true, opacity: 0, depthWrite: false, fog: false
        })

        @stars = Three::Points.new(geometry, material)

        @scene.add(@stars)
    end

    def create_moon()
        material = Three::MeshBasicMaterial.new({ fog: false })

        # Brighter than 1 so bloom picks it up.
        material.color.setRGB(3, 3, 3.3)

        @moon = Three::Mesh.new(Three::SphereGeometry.new(28, 24, 12), material)

        @scene.add(@moon)
    end

    def create_lights()
        @csm = Three::CSM.new({
            camera: @camera,
            parent: @scene,
            cascades: 3,
            maxFar: SHADOW_DISTANCE,
            mode: 'practical',
            shadowMapSize: 2048,
            shadowBias: -0.0001,
            lightDirection: Three::Vector3.new(-1, -1, -1).normalize(),
            lightIntensity: 3,
            lightFar: 2000,
            lightMargin: 200
        })

        @csm.fade = true

        @csm_lights = @csm.lights

        @csm_lights.each { |light| light.shadow.normalBias = 0.05 }

        @hemisphere = Three::HemisphereLight.new('white', 'gray', 0.5)

        @scene.add(@hemisphere)
    end

    def create_environment()
        @pmrem = Three::PMREMGenerator.new(@renderer)

        @environment_scene = Three::Scene.new()

        sky = Three::Sky.new()

        sky.material = @sky.material
        sky.scale.setScalar(50)

        @environment_scene.add(sky)
    end

    def update_sky(sample)
        sun = sample[:sun_direction]

        @sky_uniforms.sunPosition.value.set(sun[0], sun[1], sun[2])
        @sky_uniforms.turbidity.value = sample[:turbidity]
        @sky_uniforms.rayleigh.value = sample[:rayleigh]
        @sky_uniforms.mieCoefficient.value = sample[:mie]

        @stars.material.opacity = sample[:stars]
    end

    def update_moon(sample, position)
        moon = sample[:moon_direction]

        @moon.position.set(position.x + moon[0] * MOON_DISTANCE, position.y + moon[1] * MOON_DISTANCE, position.z + moon[2] * MOON_DISTANCE)

        @moon.visible = moon[1] > -0.05
    end

    def update_lights(sample)
        direction = sample[:light_direction]
        color = sample[:sun_color]
        intensity = sample[:sun_intensity]

        @csm.lightDirection.set(-direction[0], -direction[1], -direction[2])

        @csm_lights.each do |light|
            light.intensity = intensity
            light.color.setRGB(color[0], color[1], color[2], 'srgb')
        end

        sky = sample[:hemisphere_sky]
        ground = sample[:hemisphere_ground]

        @hemisphere.color.setRGB(sky[0], sky[1], sky[2], 'srgb')
        @hemisphere.groundColor.setRGB(ground[0], ground[1], ground[2], 'srgb')
        @hemisphere.intensity = sample[:hemisphere_intensity]

        @scene.environmentIntensity = sample[:environment]

        @renderer.toneMappingExposure = sample[:exposure]
    end

    def update_fog(sample)
        color = sample[:fog_color]

        @scene.fog.color.setRGB(color[0], color[1], color[2], 'srgb')
        @scene.fog.density = sample[:fog_density]
    end

    def refresh_environment(time)
        if @environment_key
            hour, clouds = @environment_key

            return if (time.hour - hour).abs < ENVIRONMENT_STEP && (time.cloudiness - clouds).abs < 0.01
        end

        @environment_key = [ time.hour, time.cloudiness ]

        @environment_target.dispose() if @environment_target

        @environment_target = @pmrem.fromScene(@environment_scene, 0, 0.1, 100)

        @scene.environment = @environment_target.texture
    end
end
