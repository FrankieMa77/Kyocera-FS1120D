import Dispatch
import Foundation
import RasterWrapKit

let wrapper = Wrapper()
signal(SIGTERM, SIG_IGN)
let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
source.setEventHandler { wrapper.requestTermination() }
source.resume()

exit(wrapper.run(arguments: CommandLine.arguments))
