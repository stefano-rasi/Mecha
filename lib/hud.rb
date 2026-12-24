require 'opal'

require 'lib/js/document'

# In-game HUD (markup in views/game.slim, style in styles/hud.css):
# frame status, environment readouts, status chips and an alarm banner.
class Hud
    REFRESH = 0.1
    ALERT_TIME = 1.6

    def initialize()
        @root = Document.getElementById('hud')

        @fields = {}

        %w[armor boost-state speed altitude clock cloud haze fires craters].each do |name|
            @fields[name] = Document.getElementById(name == 'clock' ? 'hud-clock' : "hud-#{name}")
        end

        @boost = Document.getElementById('hud-boost')
        @posture = Document.getElementById('hud-posture')

        @target = Document.getElementById('hud-target')
        @target_name = Document.getElementById('target-name')
        @target_integrity = Document.getElementById('target-integrity')
        @target_posture = Document.getElementById('target-posture')
        @marker = Document.getElementById('lock-marker')

        @chips = {}

        nodes = Document.querySelectorAll('[data-status]')

        nodes.length.times do |index|
            chip = nodes.item(index)

            @chips[chip.dataset.status] = chip
        end

        @alert = Document.getElementById('alert')
        @alert_jp = Document.getElementById('alert-jp')
        @alert_code = Document.getElementById('alert-code')
        @alert_left = 0

        @elapsed = REFRESH
        @visible = true
    end

    attr_reader :visible

    def visible=(value)
        @visible = value

        @root.classList.toggle('hidden', !value)
    end

    # level: 'red' or 'orange'.
    def alert(code, jp, level)
        @alert_code.textContent = code
        @alert_jp.textContent = jp

        @alert.classList.remove('show')
        @alert.classList.toggle('red', level == 'red')

        # Restart the flash animation.
        @alert.offsetWidth
        @alert.classList.add('show')

        @alert_left = ALERT_TIME
    end

    # state: status, armor, posture (0..1), target (nil or name, integrity, posture,
    # staggered, screen [x, y]), boost (0..1), speed (m/s), altitude, hour, cloudiness,
    # haze, fires, craters.
    def update(dt, state)
        if @alert_left > 0
            @alert_left -= dt

            @alert.classList.remove('show') if @alert_left <= 0
        end

        # The lock marker follows the target every frame.
        place_marker(state[:target])

        @elapsed += dt

        return if !@visible || @elapsed < REFRESH

        @elapsed = 0

        @chips.each { |status, chip| chip.classList.toggle('on', status == state[:status]) }

        boost = state[:boost]

        @boost.style.width = "#{(boost * 100).round}%"

        @fields['boost-state'].textContent = boost >= 1 ? 'READY' : 'CHARGING'
        @fields['boost-state'].classList.toggle('charging', boost < 1)

        @fields['armor'].textContent = state[:armor].round.to_s
        @posture.style.width = "#{(state[:posture] * 100).round}%"

        show_target(state[:target])
        @fields['speed'].textContent = (state[:speed].abs * 3.6).round.to_s
        @fields['altitude'].textContent = format('%.1f', state[:altitude])

        hours = state[:hour].floor
        minutes = ((state[:hour] - hours) * 60).floor

        @fields['clock'].textContent = format('%02d:%02d', hours, minutes)
        @fields['cloud'].textContent = (state[:cloudiness] * 100).round.to_s
        @fields['haze'].textContent = (state[:haze] * 100).round.to_s
        @fields['fires'].textContent = state[:fires].to_s
        @fields['craters'].textContent = state[:craters].to_s
    end

    private

    def place_marker(target)
        screen = target && target[:screen]

        @marker.classList.toggle('on', !screen.nil?)

        return unless screen

        @marker.style.left = "#{screen[0].round}px"
        @marker.style.top = "#{screen[1].round}px"
    end

    def show_target(target)
        @target.classList.toggle('on', !target.nil?)

        return unless target

        @target_name.textContent = target[:name]
        @target_integrity.style.width = "#{(target[:integrity] * 100).round}%"
        @target_posture.style.width = "#{(target[:posture] * 100).round}%"
        @target.classList.toggle('staggered', target[:staggered])
        @target.dataset.state = target[:state]
    end
end
