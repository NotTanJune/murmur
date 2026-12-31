import Foundation
extension Bundle { static var module: Bundle { Bundle(path: Bundle.main.bundlePath + "/res") ?? .main } }
