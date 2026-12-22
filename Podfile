platform :ios, '16.0'
use_frameworks!

target 'NovaIPTV' do
  # VLC motoru: MKV/TS ve süresi olmayan dosyalarda ileri-geri sarma
  pod 'MobileVLCKit', '~> 3.6'
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
    end
  end
end
