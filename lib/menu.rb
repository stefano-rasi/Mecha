require 'opal'

require 'lib/js/document'

# Debug console (Esc). Buttons carry data-action (and optional data-value);
# inputs carry data-setting; spans with data-display show a setting's value.
# The game supplies callables: action(name, value), setting(name, value),
# state() -> { setting name => value }, and on_close (recaptures the mouse).
# The controls panel lists every Input action with two rebindable slots.
class Menu
    SYNC = 0.25

    def initialize(action, setting, state, input, on_close)
        @action = action
        @setting = setting
        @state = state
        @input = input
        @on_close = on_close
        @capture = nil

        @element = Document.getElementById('menu')
        @open = false
        @elapsed = 0

        @inputs = {}
        @displays = {}

        build_bindings()
        bind_actions()
        bind_settings()
    end

    def open?
        @open
    end

    def toggle()
        cancel_capture()

        @open = !@open

        @element.classList.toggle('open', @open)

        if @open
            sync()
            refresh_bindings()
        else
            @on_close.call
        end
    end

    def capturing?
        !@capture.nil?
    end

    # The next key or mouse button after clicking a binding slot: Esc cancels,
    # Backspace or Delete clears the slot.
    def capture(code)
        action, slot = @capture

        @capture = nil

        unless code == 'Escape'
            @input.bind(action, slot, %w[Backspace Delete].include?(code) ? nil : code)
        end

        refresh_bindings()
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

    def build_bindings()
        list = Document.getElementById('bindings')

        @slots = []

        Input::ACTIONS.each do |action, name, _|
            row = Document.createElement('div')

            row.className = 'binding'

            label = Document.createElement('span')

            label.className = 'name'
            label.textContent = name

            row.appendChild(label)

            2.times do |slot|
                button = Document.createElement('button')

                button.className = 'slot'

                button.addEventListener('click') do |event|
                    Native(event).stopPropagation()

                    start_capture(action, slot)
                end

                row.appendChild(button)

                @slots << [ action, slot, button ]
            end

            list.appendChild(row)
        end
    end

    def start_capture(action, slot)
        cancel_capture()

        @capture = [ action, slot ]

        refresh_bindings()
    end

    def cancel_capture()
        return unless @capture

        @capture = nil

        refresh_bindings()
    end

    def refresh_bindings()
        @slots.each do |action, slot, button|
            waiting = @capture && @capture[0] == action && @capture[1] == slot

            button.textContent = waiting ? 'premi…' : Input.label(@input.bindings[action][slot])
            button.classList.toggle('active', waiting)
        end
    end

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
            when 'sensitivity' then format('%.1f', value * 1000)
            else value.to_s
        end
    end
end
