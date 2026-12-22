import DMActionCLICore
import Foundation

// The composition root: the one place that picks the live parts.
let coordinator = RunCoordinator(
    threads: LiveThreadStarter(), identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory(),
    pauser: LivePauser())
let dispatcher = CommandDispatcher(coordinator: coordinator, output: StandardStreams())
exit(dispatcher.run(arguments: Array(CommandLine.arguments.dropFirst())))
