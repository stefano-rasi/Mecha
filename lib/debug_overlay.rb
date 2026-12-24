require 'opal'

require 'lib/js/document'

# Frame rate, draw calls and time of day in the top-left corner (F3).
class DebugOverlay
    REFRESH = 0.5

    def initialize(renderer)
        @renderer = renderer
        @element = Document.getElementById('debug')
        @visible = true
        @frames = 0
        @elapsed = 0
    end

    attr_reader :visible

    def toggle()
        @visible = !@visible

        @element.style.display = @visible ? 'block' : 'none'
    end

    def update(dt, time, extra = [])
        @frames += 1
        @elapsed += dt

        return if !@visible || @elapsed < REFRESH

        fps = @frames / @elapsed

        @frames = 0
        @elapsed = 0

        info = @renderer.info.render

        hours = time.hour.floor
        minutes = ((time.hour - hours) * 60).floor

        @element.textContent = [
            "FPS #{fps.round}   draw call #{info.calls}   triangoli #{(info.triangles / 1000).round}k",
            "ora #{format('%02d:%02d', hours, minutes)}   nuvole #{(time.cloudiness * 100).round}%   tempo #{time.flowing ? 'scorre' : 'fermo'}",
            "preset #{time.preset || '-'}"
        ].concat(extra).join("\n")
    end
end
