import Foundation

exit(await CLI.run(Array(CommandLine.arguments.dropFirst()), environment: .live(), output: StandardStreams()))
