"""Measure source coroutine frame layouts with bit and Clang on the same target."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SOURCES = (
    'examples/filecopy/main.goose',
    'test/codegen/async_stream_storage.goose',
    'test/codegen/async_recursive_await.goose',
    'test/codegen/async_frame_slot_reuse.goose',
)
DECLARATION = re.compile(r'^async (?:coro )?fn (\w+)\(')


def frame_sizes(compiler, clang, source, generated):
    subprocess.run([compiler, '-O0', '-g', '-o', generated, source], check=True)
    layouts = subprocess.check_output(
        [clang, '-Xclang', '-fdump-record-layouts', '-fsyntax-only', generated], text=True)
    sizes = {}
    for record in layouts.split('*** Dumping AST Record Layout'):
        frame = re.match(r'\s*0 \| struct _coroutine(\d+)_g\n', record)
        if frame:
            size = re.search(r'\[sizeof=(\d+), align=\d+\]', record)
            if not size:
                raise ValueError(f'Clang omitted the layout size for {frame[0].strip()}')
            sizes[frame[1]] = int(size[1])

    # Resolve private serial numbers via the constructor's debug location.
    # The fixtures call each declared coroutine in one specialization.
    declarations = {line: match[1] for line, text in enumerate(source.read_text(encoding='utf-8').splitlines(), 1)
                    if (match := DECLARATION.match(text))}
    measured = {}
    debug = json.loads(generated.with_suffix('.debug.json').read_text(encoding='utf-8'))
    for function in debug['functions']:
        constructor = re.fullmatch(r'#create(\d+)', function['name'])
        if not constructor or Path(function['file']).resolve() != source:
            continue
        line = function['line']
        if line in measured:
            raise ValueError(f'multiple frame layouts at {source}:{line}')
        measured[line] = sizes[constructor[1]]
    if not declarations or measured.keys() != declarations.keys():
        raise ValueError(f'frame declarations and emitted constructors differ for {source}')
    return [(line, name, measured[line]) for line, name in declarations.items()]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bit', type=Path, help='compiler executable to measure')
    parser.add_argument('--clang', default='clang', help='Clang executable for this target')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        generated = Path(directory) / 'frames.c'
        for source in SOURCES:
            for line, name, size in frame_sizes(args.bit.resolve(), args.clang, ROOT / source, generated):
                print(f'{source}:{line} {name} {size}')


if __name__ == '__main__':
    main()
