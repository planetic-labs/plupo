#!/usr/bin/osascript

# @raycast.schemaVersion 1
# @raycast.title Add Finder Selection to Plupo
# @raycast.mode silent
# @raycast.packageName Plupo

tell application id "com.apple.finder" to set selectedItems to (get selection) as alias list
if selectedItems is {} then error "Select one or more files in Finder first."

set quotedPaths to ""
repeat with selectedItem in selectedItems
    set quotedPaths to quotedPaths & " " & quoted form of POSIX path of selectedItem
end repeat
do shell script "/usr/bin/open -g -b org.plupo.Plupo --" & quotedPaths
