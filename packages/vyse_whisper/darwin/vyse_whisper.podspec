Pod::Spec.new do |s|
  s.name             = 'vyse_whisper'
  s.version          = '1.0.0'
  s.summary          = "whisper.cpp for VyseTV's automatic subtitle sync"
  s.description      = <<-DESC
whisper.cpp v1.9.6 with its ggml (CPU; Accelerate on macOS) and the app's bridge
(android/app/src/main/cpp/vysetv_whisper.cpp) as one static library, VyseWhisper.xcframework, made
by ../tool/build_apple.sh. The pod is a framework of the app; Dart finds the bridge's functions in
it by name (lib/data/subtitles/whisper_sync.dart, DynamicLibrary.process()).
                       DESC
  s.homepage         = 'https://vysetv.cc'
  s.license          = { :type => 'MIT' }
  s.author           = 'VyseTV'
  s.source           = { :path => '.' }
  # (a table of the bridge's functions: nothing native calls them, so without it the framework
  # would take nothing from the library)
  s.source_files     = 'Classes/**/*'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.5'
  # (the Podfile Flutter writes for macOS asks for 10.15; the app itself starts at 14.0, which the
  # library is built for)
  s.osx.deployment_target = '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }

  # What whisper.cpp's ggml links against (Accelerate: vector work, and on macOS the matrix work)
  s.frameworks = 'Accelerate'
  s.libraries = 'c++'

  # Built by ../tool/build_apple.sh <macos|ios> VyseWhisper.xcframework before the app's build (the
  # GitHub jobs do; a local pod is never fetched, so a prepare_command would not run)
  s.vendored_frameworks = 'VyseWhisper.xcframework'
end
