# 兼容尚未配置扩展描述文件的 TestFlight 构建。只在临时签名工程中执行。
require 'xcodeproj'

project = Xcodeproj::Project.open(File.join(__dir__, 'Runner.xcodeproj'))
runner = project.targets.find { |target| target.name == 'Runner' }
runner.build_configurations.each do |config|
  config.build_settings.delete('CODE_SIGN_ENTITLEMENTS')
end
runner.copy_files_build_phases.select { |phase| phase.name == 'Embed App Extensions' }.each(&:remove_from_project)
runner.dependencies.select { |dep| dep.target&.name == 'RadioWidget' }.each(&:remove_from_project)
project.save
