namespace :node do
    output = 'public/three.js'

    modules = 'node_modules/.package-lock.json'

    file modules => 'package.json' do
        sh 'npm', 'install'
    end

    file output => [ modules, 'webpack.config.js', *FileList['node/**/*.js'] ] do
        sh 'npx', 'webpack'
    end

    task build: output
end

task :start, [:port] => 'node:build' do |task, arguments|
    port = arguments.fetch(:port, '12080')

    ruby 'app.rb', '-p', port, '-o', '127.0.0.1'
end

task default: 'node:build'
