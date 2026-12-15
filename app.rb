require 'json'
require 'base64'

require 'opal'
require 'sinatra'

JAVASCRIPT = {}

get '/' do
    send_file 'templates/game.html'
end

get '/styles/*' do |path|
    send_file File.join('styles', path)
end

get '/game.js' do
    content_type 'application/javascript'

    files = Dir['views/**/*.rb', 'lib/**/*.rb']

    version = files.map { |file| [file, File.mtime(file)] }

    if JAVASCRIPT[:version] != version
        builder = Opal::Builder.new

        builder.append_paths('.')

        builder.build('views/game.rb')

        source_map = Base64.strict_encode64(JSON.dump(builder.source_map.as_json))

        JAVASCRIPT[:code] = "#{builder}\n//# sourceMappingURL=data:application/json;base64,#{source_map}"
        JAVASCRIPT[:version] = version
    end

    JAVASCRIPT[:code]
end
