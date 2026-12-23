ObjC.import('Foundation')
const out = (s) => $.NSFileHandle.fileHandleWithStandardOutput.writeData($(s + '\n').dataUsingEncoding(4))
ObjC.registerSubclass({ name: 'LLNotes', methods: { 'got:': { types: ['void', ['id']], implementation: (n) => {
  try { out(ObjC.unwrap($.NSDate.date.timeIntervalSince1970) + ' ' + ObjC.unwrap(n.name) + ' ' + JSON.stringify(ObjC.deepUnwrap(n.userInfo))) } catch (e) { out('ERR ' + e) }
} } } })
const o = $.LLNotes.alloc.init
for (const n of ['com.apple.Music.playerInfo', 'com.apple.iTunes.playerInfo', 'com.apple.Music.sourceSaved']) $.NSDistributedNotificationCenter.defaultCenter.addObserverSelectorNameObject(o, 'got:', n, $())
out('listening')
for (let i = 0; i < 480; i++) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.25))
