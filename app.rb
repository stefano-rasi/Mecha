require 'bundler/setup'

require 'json'
require 'base64'

require 'opal'
require 'slim'
require 'sinatra'

JAVASCRIPT = {}

get '/' do
    slim :game
end

get '/styles/*' do |path|
    send_file File.join('styles', path)
end

get '/assets/*' do |path|
    send_file File.join('assets', path)
end

get '/game.js' do
    content_type 'application/javascript'

    files = Dir['lib/**/*.rb']

    version = files.map { |file| [file, File.mtime(file)] }

    if JAVASCRIPT[:version] != version
        builder = Opal::Builder.new

        builder.append_paths('.')

        builder.build('lib/game.rb')

        source_map = Base64.strict_encode64(JSON.dump(builder.source_map.as_json))

        JAVASCRIPT[:code] = "#{builder}\n//# sourceMappingURL=data:application/json;base64,#{source_map}"
        JAVASCRIPT[:version] = version
    end

    JAVASCRIPT[:code]
end
