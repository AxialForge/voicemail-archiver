import Foundation
import MadeUpData

guard CommandLine.arguments.count == 2 else { print("usage: make-demo <new folder>"); exit(2) }
let home = URL(fileURLWithPath: CommandLine.arguments[1])
guard !FileManager.default.fileExists(atPath: home.path) else { print("That folder already exists."); exit(1) }
try MadeUpHome.everything(home)
print("Made-up home folder: \(home.path)")
