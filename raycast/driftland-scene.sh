#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Set Driftland Scene
# @raycast.mode silent
# @raycast.packageName Driftland
# @raycast.icon 🏝️
# @raycast.argument1 { "type": "text", "placeholder": "Scene name" }
# Documentation:
# @raycast.description Switch to a scene by name, e.g. neon city

name=$(printf %s "$1" | sed "s/ /%20/g")
open -g "driftland://scene/$name"
