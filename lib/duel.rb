require 'opal'

# Melee contact between two combatants ({ mecha:, fighter:, name: }).
# An active attack connects once if the defender is within reach and in
# front of the attacker; dodge invulnerability evades it, a parry facing the
# attacker deflects it, otherwise it hits and knocks the defender back.
module Duel
    ARC = 65 * Math::PI / 180
    PARRY_ARC = 100 * Math::PI / 180
    HEIGHT = 6

    # Returns [:hit | :parry | :evade, attacker, defender, contact [x, y, z], move] or nil.
    def self.resolve(attacker, defender)
        fighter = attacker[:fighter]
        target = defender[:fighter]

        return nil unless fighter.striking?
        return nil if target.destroyed?

        a = attacker[:mecha].motion
        d = defender[:mecha].motion

        dx = d.x - a.x
        dz = d.z - a.z

        distance = Math.hypot(dx, dz)
        move = fighter.move

        return nil if distance > move[:reach] || (d.y - a.y).abs > HEIGHT
        return nil if angle(Math.atan2(dx, dz) - a.yaw).abs > ARC

        fighter.mark_hit

        contact = [ a.x + dx * 0.6, (a.y + d.y) / 2 + 6, a.z + dz * 0.6 ]

        if target.invulnerable?
            [ :evade, attacker, defender, contact, move ]
        elsif target.parrying? && angle(Math.atan2(-dx, -dz) - d.yaw).abs < PARRY_ARC
            fighter.parried(move)
            target.parry_success()

            [ :parry, attacker, defender, contact, move ]
        else
            target.take_hit(move)

            d.impulse(dx, dz, move[:heavy] ? 9 : 5, 0.25, :knockback)

            [ :hit, attacker, defender, contact, move ]
        end
    end

    def self.angle(value)
        (value + Math::PI) % (Math::PI * 2) - Math::PI
    end
end
