require 'opal'
require 'native'

# Exponential height fog: thick in valleys, thinner on peaks and looking up.
# Replaces three.js fog chunks globally, so call install() before the first render.
# Density comes from scene.fog (FogExp2); FALLOFF and BASE_HEIGHT are fixed.
module HeightFog
    FALLOFF = 0.012
    BASE_HEIGHT = 0.0

    PARS_VERTEX = <<~'GLSL'
        #ifdef USE_FOG
            varying vec3 vFogWorldPosition;
        #endif
    GLSL

    VERTEX = <<~'GLSL'
        #ifdef USE_FOG
            vFogWorldPosition = ( inverse( viewMatrix ) * mvPosition ).xyz;
        #endif
    GLSL

    PARS_FRAGMENT = <<~'GLSL'
        #ifdef USE_FOG
            uniform vec3 fogColor;
            varying vec3 vFogWorldPosition;
            #ifdef FOG_EXP2
                uniform float fogDensity;
            #else
                uniform float fogNear;
                uniform float fogFar;
            #endif
        #endif
    GLSL

    FRAGMENT = <<~'GLSL'
        #ifdef USE_FOG
            vec3 fogRay = vFogWorldPosition - cameraPosition;
            float fogDistance = length( fogRay );
            #ifdef FOG_EXP2
                float fogHeight = max( cameraPosition.y - HEIGHT_FOG_BASE, -50.0 );
                float fogSlope = HEIGHT_FOG_FALLOFF * fogRay.y;
                float fogIntegral = abs( fogSlope ) > 0.0001 ? ( 1.0 - exp( - fogSlope ) ) / fogSlope : 1.0;
                float fogFactor = 1.0 - exp( - fogDensity * exp( - HEIGHT_FOG_FALLOFF * fogHeight ) * fogIntegral * fogDistance );
            #else
                float fogFactor = smoothstep( fogNear, fogFar, fogDistance );
            #endif
            gl_FragColor.rgb = mix( gl_FragColor.rgb, fogColor, fogFactor );
        #endif
    GLSL

    def self.install()
        chunks = $$[:THREE][:ShaderChunk]

        constants = "#define HEIGHT_FOG_FALLOFF #{'%.5f' % FALLOFF}\n#define HEIGHT_FOG_BASE #{'%.3f' % BASE_HEIGHT}\n"

        chunks[:fog_pars_vertex] = PARS_VERTEX
        chunks[:fog_vertex] = VERTEX
        chunks[:fog_pars_fragment] = constants + PARS_FRAGMENT
        chunks[:fog_fragment] = FRAGMENT
    end
end
