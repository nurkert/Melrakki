Pod::Spec.new do |s|
  s.name = 'playback_prototype'
  s.version = '0.0.1'
  s.summary = 'Prototype 11.'
  s.homepage = 'https://example.org'
  s.license = { :type => 'AGPL-3.0-or-later' }
  s.author = 'Prototype'
  s.source = { :path => '.' }
  s.source_files = 'playback_prototype/Sources/playback_prototype/**/*'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.swift_version = '5.0'
end
