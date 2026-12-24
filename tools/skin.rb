require 'json'

require_relative '../lib/skeleton'

class Skin
    SEED_RADIUS = 0.03

    WELD_PRECISION = 1e5

    def initialize(glb_file)
        read_glb(glb_file)
    end

    def write(file)
        weld()
        connect()
        seed()
        spread()

        File.binwrite(file, @weld.map { |node| @labels[node] }.pack('C*'))
    end

    private

    def read_glb(file)
        data = File.binread(file)

        json_length = data[12, 4].unpack1('V')

        json = JSON.parse(data[20, json_length])

        binary_offset = 20 + json_length + 8

        primitive = json['meshes'][0]['primitives'][0]

        read = lambda do |accessor_index, format, size|
            accessor = json['accessors'][accessor_index]
            view = json['bufferViews'][accessor['bufferView']]

            offset = binary_offset + view.fetch('byteOffset', 0) + accessor.fetch('byteOffset', 0)

            data[offset, accessor['count'] * size].unpack(format)
        end

        @positions = read.call(primitive['attributes']['POSITION'], 'e*', 12)

        index_type = json['accessors'][primitive['indices']]['componentType']

        @indices = index_type == 5125 ? read.call(primitive['indices'], 'V*', 4) : read.call(primitive['indices'], 'v*', 2)
    end

    def weld()
        nodes = {}

        @points = []

        @weld = (0...@positions.size / 3).map do |vertex|
            point = @positions[vertex * 3, 3]

            nodes[point.map { |value| (value * WELD_PRECISION).round }] ||= begin
                @points << point

                @points.size - 1
            end
        end
    end

    def connect()
        degrees = Array.new(@points.size, 0)

        @indices.each_slice(3) do |triangle|
            triangle.each { |vertex| degrees[@weld[vertex]] += 2 }
        end

        @offsets = [ 0 ]

        degrees.each { |degree| @offsets << @offsets.last + degree }

        @neighbors = Array.new(@offsets.last)

        cursor = @offsets[0...-1]

        @indices.each_slice(3) do |a, b, c|
            a, b, c = @weld[a], @weld[b], @weld[c]

            [ [ a, b ], [ b, c ], [ c, a ] ].each do |from, to|
                @neighbors[cursor[from]] = to
                cursor[from] += 1

                @neighbors[cursor[to]] = from
                cursor[to] += 1
            end
        end
    end

    def seed()
        segments = Skeleton::BONES.map do |bone|
            [ Skeleton::JOINTS[bone[:head]], Skeleton::JOINTS[bone[:tail]] ]
        end

        bone = lambda { |name| Skeleton.index(name) }

        sword = [ [ -0.654, 0.64, 0.024 ], [ -0.47, -0.85, -0.09 ] ]

        @seeds = @points.map do |point|
            x, y, z = point

            if (x > 0.48 && y < 0.62) || (x > 0.28 && y < 0.6 && y > -0.6 && z > 0.14)
                bone.(:left_forearm)
            elsif x < -0.70 || distance(point, *sword) < 0.02
                bone.(:right_hand)
            elsif y > 0.86 && x.abs < 0.08
                bone.(:head)
            elsif y > 0.6 && x.abs > 0.14 && arm_distance(point, segments) > 0.07
                bone.(:chest)
            elsif y > 0.08 && y < 0.38 && ((x > -0.37 && x < -0.28) || (x > 0.22 && x < 0.28) || (x.abs < 0.1 && z.abs > 0.17))
                bone.(:pelvis)
            else
                distances = segments.map { |head, tail| distance(point, head, tail) }

                nearest = distances.min

                distances.index(nearest) if nearest < SEED_RADIUS
            end
        end
    end

    def arm_distance(point, segments)
        [ :right_upper_arm, :left_upper_arm ].map { |name|
            distance(point, *segments[Skeleton.index(name)])
        }.min
    end

    def spread()
        @labels = @seeds.dup

        distances = Array.new(@points.size, Float::INFINITY)

        heap = Heap.new

        @seeds.each_with_index do |label, node|
            if label
                distances[node] = 0

                heap.push(0, node)
            end
        end

        until heap.empty?
            distance, node = heap.pop

            next if distance > distances[node]

            (@offsets[node]...@offsets[node + 1]).each do |edge|
                neighbor = @neighbors[edge]

                candidate = distance + length(@points[node], @points[neighbor])

                if candidate < distances[neighbor]
                    distances[neighbor] = candidate

                    @labels[neighbor] = @labels[node]

                    heap.push(candidate, neighbor)
                end
            end
        end
    end

    def length(a, b)
        Math.sqrt((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2 + (a[2] - b[2]) ** 2)
    end

    def distance(point, head, tail)
        direction = [ tail[0] - head[0], tail[1] - head[1], tail[2] - head[2] ]
        offset = [ point[0] - head[0], point[1] - head[1], point[2] - head[2] ]

        t = (offset[0] * direction[0] + offset[1] * direction[1] + offset[2] * direction[2]) /
            (direction[0] ** 2 + direction[1] ** 2 + direction[2] ** 2)

        t = t.clamp(0.0, 1.0)

        length(point, [ head[0] + direction[0] * t, head[1] + direction[1] * t, head[2] + direction[2] * t ])
    end

    class Heap
        def initialize()
            @keys = []
            @values = []
        end

        def empty?
            @keys.empty?
        end

        def push(key, value)
            @keys << key
            @values << value

            index = @keys.size - 1

            while index > 0
                parent = (index - 1) / 2

                break if @keys[parent] <= @keys[index]

                swap(index, parent)

                index = parent
            end
        end

        def pop()
            top = [ @keys[0], @values[0] ]

            last_key = @keys.pop
            last_value = @values.pop

            unless @keys.empty?
                @keys[0] = last_key
                @values[0] = last_value

                index = 0

                loop do
                    left = index * 2 + 1
                    right = left + 1

                    smallest = index

                    smallest = left if left < @keys.size && @keys[left] < @keys[smallest]
                    smallest = right if right < @keys.size && @keys[right] < @keys[smallest]

                    break if smallest == index

                    swap(index, smallest)

                    index = smallest
                end
            end

            top
        end

        private

        def swap(a, b)
            @keys[a], @keys[b] = @keys[b], @keys[a]
            @values[a], @values[b] = @values[b], @values[a]
        end
    end
end

if __FILE__ == $0
    glb_file, skin_file = ARGV

    Skin.new(glb_file).write(skin_file)
end
