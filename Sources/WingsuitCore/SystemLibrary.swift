import Darwin
import Foundation

/// Functions of macOS that have no header. Each one is looked up by its name when it's needed. A version of macOS that hasn't got it costs that
/// one command, and nothing else.
public enum SystemLibrary: String {
  case skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
  case displays = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
  case brightness = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
  case login = "/System/Library/PrivateFrameworks/login.framework/login"
  case bluetooth = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"
  case dock =
    "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"

  public func function<T>(_ name: String, as type: T.Type) -> T? {
    guard let library = dlopen(rawValue, RTLD_LAZY), let symbol = dlsym(library, name) else {
      return nil
    }
    return unsafeBitCast(symbol, to: type)
  }

  /// A new object of a class in this library.
  public func object(_ name: String) -> NSObject? {
    guard dlopen(rawValue, RTLD_LAZY) != nil, let type = NSClassFromString(name) as? NSObject.Type
    else { return nil }
    return type.init()
  }
}

extension NSObject {
  /// Calls a method that takes or returns something else than objects.
  public func method<T>(_ name: String, as type: T.Type) -> (Selector, T)? {
    let selector = NSSelectorFromString(name)
    guard responds(to: selector), let code = method(for: selector) else { return nil }
    return (selector, unsafeBitCast(code, to: type))
  }
}
