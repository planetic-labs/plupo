#!/bin/sh
# Use macOS JavaScript for Automation to handle JSON escaping.
exec /usr/bin/osascript -l JavaScript -e '
ObjC.import("Foundation")
const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
const request = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js)
JSON.stringify({status: "success", items: [{type: "text", text: request.items.map(i => i.path).join("\n")}]})
'
