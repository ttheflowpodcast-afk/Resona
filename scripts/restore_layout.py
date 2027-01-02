"""Recover the original serialization of a reproducible Core ML export.

The recipe contains only package UUIDs, the original conversion date, and
protobuf map-key permutations. It contains no model parameters or graph data.
The regenerated spec must be semantically identical before bytes are accepted.
"""
import json
from collections import defaultdict
from pathlib import Path
from google.protobuf.internal.decoder import _DecodeVarint
from google.protobuf.message_factory import GetMessageClass
from coremltools.proto.Model_pb2 import Model


def walk(data, descriptor, orders, record):
    fields = []
    groups = defaultdict(list)
    pos = 0
    while pos < len(data):
        start = pos
        tag, pos = _DecodeVarint(data, pos)
        wire = tag & 7
        field = descriptor.fields_by_number[tag >> 3]
        offset = None
        if wire == 0:
            _, pos = _DecodeVarint(data, pos)
        elif wire in (1, 5):
            pos += 8 if wire == 1 else 4
        elif wire == 2:
            length, pos = _DecodeVarint(data, pos)
            offset = pos
            pos += length
        else:
            raise ValueError('Unsupported protobuf field')
        if pos > len(data):
            raise ValueError('Truncated specification')
        nested = field.message_type
        if nested is not None and nested.GetOptions().map_entry:
            key = GetMessageClass(nested).FromString(data[offset:pos]).key
            groups[tag].append((key, len(fields)))
        fields.append((data[start:pos], nested, offset-start if offset is not None else None))
    for tag, pairs in sorted(groups.items()):
        if len(pairs) < 2:
            continue
        ascending = [i for _, i in sorted(pairs)]
        if record:
            order = [ascending.index(i) for _, i in pairs]
            orders.append(order)
        else:
            order = next(orders)
            if sorted(order) != list(range(len(pairs))):
                raise ValueError('Invalid map order')
            canonical = [fields[i] for i in ascending]
            for (_, i), index in zip(pairs, order):
                fields[i] = canonical[index]
    parts = []
    for chunk, nested, offset in fields:
        if nested is not None:
            chunk = chunk[:offset] + walk(chunk[offset:], nested, orders, record)
        parts.append(chunk)
    return b''.join(parts)


def layout(folder, recipe=None):
    capture = recipe is None
    manifest = folder/'Manifest.json'
    meta = json.loads(manifest.read_bytes())
    spec = folder/'Data/com.apple.CoreML/model.mlmodel'
    original = spec.read_bytes()
    model = Model.FromString(original)
    info = model.description.metadata.userDefined
    key = 'com.github.apple.coremltools.conversion_date'
    paths = {v['path']: k for k, v in meta['itemInfoEntries'].items()}
    if capture:
        recipe = dict(date=info[key], ids=paths, maps=[])
        if walk(original, model.DESCRIPTOR, recipe['maps'], True) != original:
            raise ValueError('Serialization changed')
        return recipe
    if set(paths) != set(recipe['ids']):
        raise ValueError('Unexpected package layout')
    info[key] = recipe['date']
    orders = iter(recipe['maps'])
    result = walk(model.SerializeToString(), model.DESCRIPTOR, orders, False)
    if next(orders, None) is not None or Model.FromString(result) != model:
        raise ValueError('Changed Core ML specification')
    previous = meta['itemInfoEntries']
    primary = previous[meta['rootModelIdentifier']]['path']
    meta['rootModelIdentifier'] = recipe['ids'][primary]
    meta['itemInfoEntries'] = {recipe['ids'][v['path']]:v for v in previous.values()}
    manifest.write_text(json.dumps(meta, indent=4, sort_keys=True)+'\n')
    spec.write_bytes(result)
