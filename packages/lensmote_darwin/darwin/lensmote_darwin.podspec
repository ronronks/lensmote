Pod::Spec.new do |s|
  s.name = 'lensmote_darwin'
  s.version = '0.1.0'
  s.summary = 'USB, Bluetooth and system services for Lensmote.'
  s.homepage = 'https://flutter.dev'
  s.license = { :type => 'MIT' }
  s.author = 'Lensmote contributors'
  s.source = { :path => '.' }
  s.source_files = 'lensmote_darwin/Sources/lensmote_darwin/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '16.0'
  s.osx.deployment_target = '12.0'
  s.frameworks = 'ImageCaptureCore', 'CoreBluetooth'
  s.ios.frameworks = 'Photos'
  s.swift_version = '5.9'
end
