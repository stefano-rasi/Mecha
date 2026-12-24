module Skeleton
    JOINTS = {
        pelvis: [ 0, 0.20, -0.01 ],
        waist: [ 0, 0.46, 0.03 ],
        neck: [ 0, 0.81, -0.03 ],
        crown: [ 0, 0.92, -0.03 ],

        right_shoulder: [ -0.297, 0.697, -0.172 ],
        right_elbow: [ -0.399, 0.498, -0.195 ],
        right_wrist: [ -0.559, 0.353, -0.063 ],
        right_fist: [ -0.613, 0.311, -0.009 ],

        left_shoulder: [ 0.294, 0.697, 0.048 ],
        left_elbow: [ 0.37, 0.48, 0.043 ],
        left_wrist: [ 0.42, 0.253, 0.083 ],
        left_fist: [ 0.435, 0.112, 0.091 ],

        right_hip: [ -0.118, 0.155, -0.002 ],
        right_knee: [ -0.219, -0.169, -0.094 ],
        right_ankle: [ -0.27, -0.70, -0.15 ],
        right_toe: [ -0.40, -0.92, -0.10 ],

        left_hip: [ 0.126, 0.157, 0.06 ],
        left_knee: [ 0.168, -0.17, 0.022 ],
        left_ankle: [ 0.334, -0.716, 0.014 ],
        left_toe: [ 0.38, -0.92, 0.15 ]
    }

    BONES = [
        [ :pelvis, nil, :pelvis, :waist ],
        [ :chest, :pelvis, :waist, :neck ],
        [ :head, :chest, :neck, :crown ],

        [ :right_upper_arm, :chest, :right_shoulder, :right_elbow ],
        [ :right_forearm, :right_upper_arm, :right_elbow, :right_wrist ],
        [ :right_hand, :right_forearm, :right_wrist, :right_fist ],

        [ :left_upper_arm, :chest, :left_shoulder, :left_elbow ],
        [ :left_forearm, :left_upper_arm, :left_elbow, :left_wrist ],
        [ :left_hand, :left_forearm, :left_wrist, :left_fist ],

        [ :right_thigh, :pelvis, :right_hip, :right_knee ],
        [ :right_shin, :right_thigh, :right_knee, :right_ankle ],
        [ :right_foot, :right_shin, :right_ankle, :right_toe ],

        [ :left_thigh, :pelvis, :left_hip, :left_knee ],
        [ :left_shin, :left_thigh, :left_knee, :left_ankle ],
        [ :left_foot, :left_shin, :left_ankle, :left_toe ]
    ].map { |name, parent, head, tail| { name: name, parent: parent, head: head, tail: tail } }

    def self.index(name)
        BONES.index { |bone| bone[:name] == name }
    end
end
