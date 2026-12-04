# Risk assessment

High under the repository path rule because the change adds a swap catalog fixture under `Pulse/Core/Data/Mocks`. The mock is selected by the simulator harness. The live behavior changes are in the workout model and views. No server schema or stored rows are changed by this pull request.
