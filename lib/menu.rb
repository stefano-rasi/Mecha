require 'opal'

require 'lib/js/document'

# Debug console (Esc). Buttons carry data-action (and optional data-value);
# inputs carry data-setting; spans with data-display show a setting's value.
# The game supplies three callables: action(name, value), setting(name, value)
# and state() -> { setting name => value }.
class Menu
    SYNC = 0.25

    def initialize(action, setting, state)
        @action = action
        @setting = setting
        @state = state

        @element = Document.getElementById('menu')
        @open = false
        @elapsed = 0

        @inputs = {}
        @displays = {}

        bind_actions()
        bind_settings()
    end

    def open?
        @open
    end

    def toggle()
        @open = !@open

        @element.classList.toggle('open', @open)

        sync() if @open
    end

    # Keeps the controls in step with the game (time flows, F3 toggles...).
    def update(dt)
        return unless @open

        @elapsed += dt

        return if @elapsed < SYNC

        @elapsed = 0

        sync()
    end

    private

    def each_node(selector)
        nodes = Document.querySelectorAll(selector)

        nodes.length.times { |index| yield nodes.item(index) }
    end

    def bind_actions()
        each_node('[data-action]') do |button|
            name = button.dataset.action
            value = button.dataset.value

            button.addEventListener('click') do
                if name == 'close'
                    toggle()
                else
                    @action.call(name, value)

                    sync()
                end
            end
        end
    end

    def bind_settings()
        each_node('[data-setting]') do |input|
            name = input.dataset.setting

            @inputs[name] = input

            checkbox = input.type == 'checkbox'

            input.addEventListener(checkbox ? 'change' : 'input') do
                @setting.call(name, checkbox ? input.checked : input.value.to_f)

                show(name, checkbox ? input.checked : input.value.to_f)
            end
        end

        each_node('[data-display]') { |span| @displays[span.dataset.display] = span }
    end

    def sync()
        @state.call.each do |name, value|
            input = @inputs[name.to_s]

            next unless input

            if input.type == 'checkbox'
                input.checked = value
            elsif !`document.activeElement === #{input.to_n}`
                # Don't fight a slider the user is dragging.
                input.value = value.to_s
            end

            show(name.to_s, value)
        end
    end

    def show(name, value)
        span = @displays[name]

        return unless span

        span.textContent = case name
            when 'hour'
                hours = value.floor

                format('%02d:%02d', hours, ((value - hours) * 60).floor)
            when 'cloudiness' then "#{(value * 100).round}%"
            when 'scale' then "#{(value * 100).round}%"
            when 'time_speed' then format('%.2f', value)
            else value.to_s
        end
    end
end
