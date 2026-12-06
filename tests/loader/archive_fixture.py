# SPDX-License-Identifier: MIT
"""Independent wire-format samples, generated without Mine's framework writers."""
import plistlib
import struct

def keyed_sample():
    uid = plistlib.UID
    objects = ['$null', {'$class': uid(4), 'NS.objects': [uid(2), uid(2), uid(3)]},
               {'$class': uid(5), 'label': uid(3), 'back': uid(2), 'count': 17}, 'independent',
               {'$classname': 'NSArray', '$classes': ['NSArray', 'NSObject']},
               {'$classname': 'ArchiveNode', '$classes': ['ArchiveNode', 'NSObject']}]
    return plistlib.dumps({'$archiver': 'NSKeyedArchiver', '$version': 100000,
                           '$objects': objects, '$top': {'root': uid(1)}}, fmt=plistlib.FMT_BINARY)

def storyboard_sample(bundle):
    resources = bundle / 'Contents' / 'Resources' / 'Base.lproj'
    resources.mkdir(parents=True, exist_ok=True)
    (bundle / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': 'org.mine.storyboard-fixture', 'CFBundlePackageType': 'APPL',
        'CFBundleExecutable': 'StoryboardFixture', 'NSPrincipalClass': 'NibSceneApplication',
        'NSMainStoryboardFile': 'Scene',
    }))
    directory = resources / 'Scene.storyboardc'
    directory.mkdir(exist_ok=True)
    (directory / 'Info.plist').write_bytes(plistlib.dumps({
        'NSStoryboardVersion': 1,
        'NSStoryboardDesignatedEntryPointIdentifier': 'initial',
        'NSStoryboardMainMenu': 'MainMenu',
        'NSViewControllerIdentifiersToNibNames': {
            'initial': 'controller', 'named': 'controller', 'MainMenu': 'MainMenu',
        },
    }))
    uid = plistlib.UID

    def write_nib(name, records):
        classes = list(dict.fromkeys(kind for kind, _ in records))
        objects = ['$null']
        for kind, fields in records:
            objects.append({'$class': uid(len(records) + 1 + classes.index(kind)), **fields})
        objects.extend({'$classname': kind, '$classes': [kind, 'NSObject']} for kind in classes)
        (directory / (name + '.nib')).write_bytes(plistlib.dumps({
            '$archiver': 'NSKeyedArchiver', '$version': 100000, '$objects': objects,
            '$top': {'IB.objectdata': uid(1)},
        }, fmt=plistlib.FMT_BINARY))

    write_nib('controller', [
        ('NSIBObjectData', {'NSRoot': uid(2), 'NSTopLevelObjects': uid(3), 'NSConnections': uid(4)}),
        ('NSCustomObject', {'NSClassName': 'NSObject'}),
        ('NSArray', {'NS.objects': [uid(5)]}),
        ('NSArray', {'NS.objects': [uid(6), uid(7)]}),
        ('NSClassSwapper', {
            'NSClassName': 'NibSceneController', 'NSOriginalClassName': 'NSViewController',
            'NSNibName': 'scene-view', 'NSTitle': 'Archived scene',
            'NSExternalObjectsTableForViewLoading': uid(9),
        }),
        ('NSNibOutletConnector', {'NSSource': uid(2), 'NSDestination': uid(5), 'NSLabel': 'sceneController'}),
        ('NSNibOutletConnector', {'NSSource': uid(5), 'NSDestination': uid(8), 'NSLabel': 'storyboard'}),
        ('NSNibExternalObjectPlaceholder', {'NSExternalObjectPlaceholderIdentifier': 'NSStoryboardPlaceholder'}),
        ('NSDictionary', {'NS.keys': ['UpstreamPlaceholder-1'], 'NS.objects': [uid(5)]}),
    ])
    write_nib('scene-view', [
        ('NSIBObjectData', {'NSRoot': uid(2), 'NSTopLevelObjects': uid(3), 'NSConnections': uid(4)}),
        ('NSCustomObject', {'NSClassName': 'NSObject'}),
        ('NSArray', {'NS.objects': [uid(5)]}),
        ('NSArray', {'NS.objects': [uid(6)]}),
        ('NSView', {'NSFrame': '{{0, 0}, {120, 45}}'}),
        ('NSNibOutletConnector', {'NSSource': uid(7), 'NSDestination': uid(5), 'NSLabel': 'view'}),
        ('NSNibExternalObjectPlaceholder', {'NSExternalObjectPlaceholderIdentifier': 'UpstreamPlaceholder-1'}),
    ])
    write_nib('MainMenu', [
        ('NSIBObjectData', {'NSRoot': uid(2), 'NSTopLevelObjects': uid(3), 'NSConnections': uid(4)}),
        ('NSCustomObject', {'NSClassName': 'NSApplication'}),
        ('NSArray', {'NS.objects': [uid(5)]}),
        ('NSArray', {'NS.objects': [uid(6)]}),
        ('NSMenu', {'NSTitle': 'Storyboard menu'}),
        ('NSNibOutletConnector', {'NSSource': uid(2), 'NSDestination': uid(5), 'NSLabel': 'mainMenu'}),
    ])

def nib_sample():
    def varint(n):
        result = bytearray()
        while n >= 128:
            result.append(n & 127)
            n >>= 7
        result.append(n | 128)
        return bytes(result)
    def ref(index):
        return b'\x0a' + struct.pack('<I', index)
    def data(value):
        buf = value.encode()
        return b'\x08' + varint(len(buf)) + buf
    def string(value):
        return ('NSString', [('NS.bytes', data(value))])
    nodes = [
        ('NSObject', [('IB.objectdata', ref(1))]),
        ('NSIBObjectData', [('NSRoot', ref(2)), ('NSTopLevelObjects', ref(4)), ('NSConnections', ref(5))]),
        ('NSCustomObject', [('NSClassName', ref(10))]),
        ('NSButton', [('NSFrame', ref(11)), ('NSTag', b'\x02' + struct.pack('<i',41)), ('NSCell', ref(9)),
                      ('NSDoNotTranslateAutoresizingMask', b'\x05')]),
        ('NSArray', [('UINibEncoderEmptyKey', ref(3))]),
        ('NSArray', [('UINibEncoderEmptyKey', ref(6)), ('UINibEncoderEmptyKey', ref(7))]),
        ('NSNibOutletConnector', [('NSSource', ref(2)), ('NSDestination', ref(3)), ('NSLabel', ref(12))]),
        ('NSNibControlConnector', [('NSSource', ref(3)), ('NSDestination', ref(2)), ('NSLabel', ref(13))]),
        string('Go'), ('NSButtonCell', [('NSContents',ref(8)), ('NSState', b'\x04')]), string('NibOwner'),
        string('{{3, 6}, {80, 24}}'), string('go'), string('clicked:')]
    classes = list(dict.fromkeys(c for c, _ in nodes))
    keys = list(dict.fromkeys(k for _, fields in nodes for k, _ in fields))
    objects, values, value_count = bytearray(), bytearray(), 0
    for cls, fields in nodes:
        objects += varint(classes.index(cls)) + varint(value_count) + varint(len(fields))
        for k, v in fields:
            values += varint(keys.index(k)) + v
        value_count += len(fields)
    key_table = b''.join(varint(len(k)) + k.encode() for k in keys)
    names = b''.join(varint(len(c)+1) + varint(0) + c.encode()+b'\0' for c in classes)
    tables = [(len(nodes), objects), (len(keys), key_table), (value_count, values), (len(classes), names)]
    header = bytearray(b'NIBArchive' + struct.pack('<II', 1, 9))
    payload = bytearray()
    for count, table in tables:
        header += struct.pack('<II', count, 50 + len(payload))
        payload += table
    return header + payload
