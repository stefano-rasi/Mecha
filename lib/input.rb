require 'opal'
require 'json'
require 'native'

# Action-based input from keyboard and mouse. Each action has two binding
# slots (a KeyboardEvent.code such as "KeyW", or "Mouse0".."Mouse4");
# bindings, mouse sensitivity and invert-Y persist in localStorage.
class Input
    # [ action, Italian name, default bindings ]
    ACTIONS = [
        [ 'move_forward', 'Avanti', [ 'KeyW', 'ArrowUp' ] ],
        [ 'move_back', 'Indietro', [ 'KeyS', 'ArrowDown' ] ],
        [ 'move_left', 'Sinistra', [ 'KeyA', 'ArrowLeft' ] ],
        [ 'move_right', 'Destra', [ 'KeyD', 'ArrowRight' ] ],
        [ 'run', 'Corsa', [ 'ShiftLeft', nil ] ],
        [ 'jump', 'Salto', [ 'Space', nil ] ],
        [ 'dash', 'Scatto', [ 'KeyE', nil ] ],
        [ 'dodge', 'Schivata', [ 'KeyQ', nil ] ],
        [ 'light_attack', 'Attacco leggero', [ 'Mouse0', nil ] ],
        [ 'heavy_attack', 'Attacco pesante', [ 'KeyF', nil ] ],
        [ 'parry', 'Parata', [ 'Mouse2', nil ] ],
        [ 'lock_on', 'Aggancio bersaglio', [ 'Mouse1', 'Tab' ] ],
        [ 'blast', 'Esplosione (prova)', [ 'KeyX', nil ] ]
    ]

    STORAGE = 'mecharasi.controls.v1'

    DEFAULT_SENSITIVITY = 0.0025

    MOUSE_NAMES = [ 'Mouse L', 'Mouse M', 'Mouse R', 'Mouse 4', 'Mouse 5' ]

    attr_reader :bindings, :sensitivity, :invert_y

    def initialize()
        @held = {}
        @pressed = {}
        @look_x = 0
        @look_y = 0

        load()
    end

    # Raw events (code: KeyboardEvent.code or "MouseN").
    def down(code)
        return if @held[code]

        @held[code] = true

        actions_for(code).each { |action| @pressed[action] = true }
    end

    def up(code)
        @held[code] = false
    end

    def bound?(code)
        !actions_for(code).empty?
    end

    def release_all()
        @held = {}
    end

    def look(dx, dy)
        @look_x += dx
        @look_y += dy
    end

    def held?(action)
        @bindings[action].any? { |code| code && @held[code] }
    end

    # True only on the frame the action was pressed.
    def pressed?(action)
        @pressed[action] == true
    end

    # Mouse-look since the last frame, in radians.
    def look_delta
        [ @look_x * @sensitivity, @look_y * @sensitivity * (@invert_y ? -1 : 1) ]
    end

    def end_frame()
        @pressed = {}
        @look_x = 0
        @look_y = 0
    end

    def bind(action, slot, code)
        # A code drives one action slot only.
        @bindings.each_value { |codes| codes.map! { |existing| existing == code ? nil : existing } } if code

        @bindings[action][slot] = code

        save()
    end

    def sensitivity=(value)
        @sensitivity = value

        save()
    end

    def invert_y=(value)
        @invert_y = value

        save()
    end

    def reset()
        defaults()
        save()
    end

    def self.label(code)
        return '—' unless code

        if code.start_with?('Mouse')
            MOUSE_NAMES[code[5..-1].to_i] || code
        elsif code.start_with?('Key')
            code[3..-1]
        elsif code.start_with?('Digit')
            code[5..-1]
        else
            {
                'Space' => 'Spazio', 'ShiftLeft' => 'Shift', 'ShiftRight' => 'Shift D', 'ControlLeft' => 'Ctrl',
                'ControlRight' => 'Ctrl D', 'AltLeft' => 'Alt', 'ArrowUp' => '↑', 'ArrowDown' => '↓',
                'ArrowLeft' => '←', 'ArrowRight' => '→', 'Tab' => 'Tab', 'Enter' => 'Invio', 'Backquote' => '\\'
            }[code] || code
        end
    end

    private

    def actions_for(code)
        @bindings.select { |_, codes| codes.include?(code) }.keys
    end

    def defaults()
        @bindings = {}

        ACTIONS.each { |action, _, codes| @bindings[action] = codes.dup }

        @sensitivity = DEFAULT_SENSITIVITY
        @invert_y = false
    end

    def load()
        defaults()

        stored = `window.localStorage.getItem(#{STORAGE})`

        return if `#{stored} == null`

        data = JSON.parse(stored)

        (data['bindings'] || {}).each do |action, codes|
            @bindings[action] = [ codes[0], codes[1] ] if @bindings[action]
        end

        @sensitivity = data['sensitivity'] || DEFAULT_SENSITIVITY
        @invert_y = data['invert_y'] || false
    rescue StandardError
        defaults()
    end

    def save()
        data = { bindings: @bindings, sensitivity: @sensitivity, invert_y: @invert_y }.to_json

        `window.localStorage.setItem(#{STORAGE}, #{data})`
    end
end
