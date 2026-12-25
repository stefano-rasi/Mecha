require_relative 'mecha'

class Enemy
    REST = 2.5

    BOOST_DISTANCE = 25
    ATTACK_DISTANCE = 5

    def initialize(mecha)
        @mecha = mecha

        @rest = 0
    end

    def update(dt, target)
        return @mecha.update(dt) if target.defeated?

        @rest -= dt

        angle = @mecha.angle_to(target)
        distance = @mecha.distance_to(target)

        turn = angle.abs > 0.1 ? angle <=> 0 : 0

        if @rest > 0
            @mecha.update(dt, forward: -0.5, turn: turn)
        elsif distance > ATTACK_DISTANCE
            @mecha.update(dt, forward: 1, turn: turn, boost: distance > BOOST_DISTANCE)
        elsif angle.abs > 0.3
            @mecha.update(dt, turn: turn)
        else
            @mecha.update(dt, attack: true)

            @rest = REST
        end
    end
end
