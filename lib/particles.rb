require 'opal'

require 'lib/js/three'

# Pooled soft round particles drawn as GL points (sizes in metres).
# Points are skipped by the ambient-occlusion pass, so particles don't darken the scene.
class Particles
    VERTEX = <<~'GLSL'
        attribute float aSize;
        attribute float aAlpha;
        attribute vec3 aColor;

        uniform float uScale;

        varying float vAlpha;
        varying vec3 vColor;

        void main() {
            vAlpha = aAlpha;
            vColor = aColor;

            vec4 viewPosition = modelViewMatrix * vec4( position, 1.0 );

            gl_PointSize = aSize * uScale / max( - viewPosition.z, 0.1 );
            gl_Position = projectionMatrix * viewPosition;
        }
    GLSL

    FRAGMENT = <<~'GLSL'
        uniform vec3 uTint;

        varying float vAlpha;
        varying vec3 vColor;

        void main() {
            vec2 offset = gl_PointCoord - 0.5;
            float distance = dot( offset, offset ) * 4.0;

            if ( distance > 1.0 ) discard;

            float falloff = ( 1.0 - distance ) * ( 1.0 - distance );

            gl_FragColor = vec4( vColor * uTint, vAlpha * falloff );
        }
    GLSL

    def initialize(scene, capacity, additive)
        @capacity = capacity
        @particles = []

        @positions = Array.new(capacity * 3, 0)
        @colors = Array.new(capacity * 3, 0)
        @sizes = Array.new(capacity, 0)
        @alphas = Array.new(capacity, 0)

        geometry = Three::BufferGeometry.new()

        @position_attribute = attribute(geometry, 'position', @positions, 3)
        @color_attribute = attribute(geometry, 'aColor', @colors, 3)
        @size_attribute = attribute(geometry, 'aSize', @sizes, 1)
        @alpha_attribute = attribute(geometry, 'aAlpha', @alphas, 1)

        @material = Three::ShaderMaterial.new({
            uniforms: {
                uScale: { value: 500 },
                uTint: { value: Three::Vector3.new(1, 1, 1) }
            },
            vertexShader: VERTEX,
            fragmentShader: FRAGMENT,
            transparent: true,
            depthWrite: false,
            blending: additive ? Three[:AdditiveBlending] : Three[:NormalBlending]
        })

        @uniforms = @material.uniforms

        points = Three::Points.new(geometry, @material)

        points.frustumCulled = false

        scene.add(points)
    end

    # Linear colour (values above 1 glow through bloom).
    def tint(red, green, blue)
        @uniforms.uTint.value.set(red, green, blue)
    end

    # Pixels per metre at distance 1: viewport height / (2 tan(fov / 2)).
    def scale(height, fov)
        @uniforms.uScale.value = height / (2 * Math.tan(fov * Math::PI / 360))
    end

    # options: life, size (from), grow (to), alpha, color [r, g, b], drag, lift (upward acceleration).
    def emit(position, velocity, options)
        return if @particles.length >= @capacity

        @particles << {
            position: position.dup, velocity: velocity.dup, age: 0,
            life: options[:life], size: options[:size], grow: options[:grow] || options[:size],
            alpha: options[:alpha], color: options[:color], drag: options[:drag] || 1.5, lift: options[:lift] || 0
        }
    end

    def update(dt)
        @particles.each { |particle| advance(particle, dt) }

        @particles = @particles.select { |particle| particle[:age] < particle[:life] }

        @capacity.times do |index|
            particle = @particles[index]

            if particle
                write(index, particle)
            else
                @sizes[index] = 0
                @alphas[index] = 0
            end
        end

        upload(@position_attribute, @positions)
        upload(@color_attribute, @colors)
        upload(@size_attribute, @sizes)
        upload(@alpha_attribute, @alphas)
    end

    private

    def attribute(geometry, name, values, size)
        result = Three::Float32BufferAttribute.new(values, size)

        result.setUsage(Three[:DynamicDrawUsage])

        geometry.setAttribute(name, result)

        result
    end

    def advance(particle, dt)
        particle[:age] += dt

        velocity = particle[:velocity]
        position = particle[:position]

        damping = [ 1 - particle[:drag] * dt, 0 ].max

        velocity[0] *= damping
        velocity[1] = velocity[1] * damping + particle[:lift] * dt
        velocity[2] *= damping

        position[0] += velocity[0] * dt
        position[1] += velocity[1] * dt
        position[2] += velocity[2] * dt
    end

    def write(index, particle)
        t = particle[:age] / particle[:life]

        position = particle[:position]
        color = particle[:color]

        fade_in = [ t * 8, 1 ].min

        @positions[index * 3] = position[0]
        @positions[index * 3 + 1] = position[1]
        @positions[index * 3 + 2] = position[2]

        @colors[index * 3] = color[0]
        @colors[index * 3 + 1] = color[1]
        @colors[index * 3 + 2] = color[2]

        @sizes[index] = particle[:size] + (particle[:grow] - particle[:size]) * Math.sqrt(t)
        @alphas[index] = particle[:alpha] * fade_in * (1 - t) ** 1.5
    end

    def upload(attribute, values)
        attribute.array.set(values)
        attribute.needsUpdate = true
    end
end
