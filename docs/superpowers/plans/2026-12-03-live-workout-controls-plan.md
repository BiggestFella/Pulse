# Live workout controls implementation plan

1. Remove the alternate log buttons and partials state from `ActiveSetView`. Keep the primary action and the existing typed and stepper rep entry.
2. Move live swap actions to the replacement picker footer. Have the picker select every replacement without committing it. Route the primary action through the existing temporary swap and the secondary action through the saved-workout repository. Stage exercises created from the replacement picker for the same choice.
3. Update the simulator tests for rep adjustment, single and multiple variation swaps, and exercise creation. Generate the project with XcodeGen and run focused flows followed by CI.
