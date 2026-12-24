require 'opal'

require 'lib/js/three'
require 'lib/js/window'

# Render pipeline: scene (4x MSAA, half float) -> ambient occlusion -> bloom
# -> tone mapping and sRGB (OutputPass) -> colour grading and lens effects.
class PostProcessing
    GRADE_SHADER = {
        uniforms: {
            tDiffuse: { value: nil },
            uResolution: { value: Three::Vector2.new(1, 1) },
            uTime: { value: 0 },
            uSaturation: { value: 1 },
            uContrast: { value: 1 },
            uLift: { value: Three::Vector3.new(0, 0, 0) },
            uGain: { value: Three::Vector3.new(1, 1, 1) },
            uVignette: { value: 0.35 },
            uGrain: { value: 0.035 },
            uAberration: { value: 0.006 }
        },

        vertexShader: <<~'GLSL',
            varying vec2 vUv;

            void main() {
                vUv = uv;
                gl_Position = projectionMatrix * modelViewMatrix * vec4( position, 1.0 );
            }
        GLSL

        fragmentShader: <<~'GLSL'
            uniform sampler2D tDiffuse;
            uniform vec2 uResolution;
            uniform float uTime;
            uniform float uSaturation;
            uniform float uContrast;
            uniform vec3 uLift;
            uniform vec3 uGain;
            uniform float uVignette;
            uniform float uGrain;
            uniform float uAberration;

            varying vec2 vUv;

            float random( vec2 point ) {
                return fract( sin( dot( point, vec2( 12.9898, 78.233 ) ) ) * 43758.5453 );
            }

            void main() {
                vec2 offset = vUv - 0.5;
                float edge = dot( offset, offset );
                vec2 shift = offset * edge * uAberration;

                vec3 color = vec3(
                    texture2D( tDiffuse, vUv - shift ).r,
                    texture2D( tDiffuse, vUv ).g,
                    texture2D( tDiffuse, vUv + shift ).b
                );

                float luma = dot( color, vec3( 0.2126, 0.7152, 0.0722 ) );

                color = mix( vec3( luma ), color, uSaturation );
                color = ( color - 0.5 ) * uContrast + 0.5;
                color = color * uGain + uLift * ( 1.0 - color );
                color *= 1.0 - uVignette * smoothstep( 0.1, 0.6, edge );
                color += ( random( vUv * uResolution + fract( uTime ) * 100.0 ) - 0.5 ) * uGrain;

                gl_FragColor = vec4( clamp( color, 0.0, 1.0 ), 1.0 );
            }
        GLSL
    }

    def initialize(renderer, scene, camera)
        @renderer = renderer

        width = Window.innerWidth
        height = Window.innerHeight
        ratio = renderer.getPixelRatio()

        target = Three::WebGLRenderTarget.new(width * ratio, height * ratio, { type: Three[:HalfFloatType], samples: 4 })

        @composer = Three::EffectComposer.new(renderer, target)

        @composer.setPixelRatio(ratio)
        @composer.setSize(width, height)

        @composer.addPass(Three::RenderPass.new(scene, camera))

        @ambient_occlusion = Three::GTAOPass.new(scene, camera, width, height)

        @ambient_occlusion.updateGtaoMaterial({ radius: 2.0, distanceExponent: 1.5, thickness: 2.0, scale: 1.0 })
        @ambient_occlusion.blendIntensity = 1.0

        @composer.addPass(@ambient_occlusion)

        @bloom = Three::UnrealBloomPass.new(Three::Vector2.new(width, height), 0.35, 0.6, 1.1)

        @composer.addPass(@bloom)
        @composer.addPass(Three::OutputPass.new())

        @grade = Three::ShaderPass.new(GRADE_SHADER)

        @grade_uniforms = @grade.uniforms

        @composer.addPass(@grade)

        resize(width, height)
    end

    LENS = { uVignette: 0.35, uGrain: 0.035, uAberration: 0.006 }

    # Debug switches: :bloom, :ambient_occlusion, :lens.
    def enable(name, flag)
        case name
        when :bloom then @bloom.enabled = flag
        when :ambient_occlusion then @ambient_occlusion.enabled = flag
        when :lens
            LENS.each { |uniform, value| @grade_uniforms[uniform].value = flag ? value : 0 }
        end
    end

    def enabled?(name)
        case name
        when :bloom then @bloom.enabled
        when :ambient_occlusion then @ambient_occlusion.enabled
        when :lens then @grade_uniforms[:uGrain].value > 0
        end
    end

    # Rendering resolution relative to CSS pixels.
    def pixel_ratio=(ratio)
        @renderer.setPixelRatio(ratio)
        @composer.setPixelRatio(ratio)

        resize(Window.innerWidth, Window.innerHeight)
    end

    def apply(sample)
        lift = sample[:lift]
        gain = sample[:gain]

        @grade_uniforms.uSaturation.value = sample[:saturation]
        @grade_uniforms.uContrast.value = sample[:contrast]
        @grade_uniforms.uLift.value.set(lift[0], lift[1], lift[2])
        @grade_uniforms.uGain.value.set(gain[0], gain[1], gain[2])

        @bloom.strength = sample[:bloom]
    end

    def render(dt)
        @grade_uniforms.uTime.value = @grade_uniforms.uTime.value + dt

        @composer.render(dt)
    end

    def resize(width, height)
        @composer.setSize(width, height)

        @grade_uniforms.uResolution.value.set(width, height)
    end
end
