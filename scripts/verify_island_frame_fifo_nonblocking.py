#!/usr/bin/env python3
"""Prove the shared Island/Dock frame reader rejects FIFO without hanging."""
from pathlib import Path
import os
import subprocess
import tempfile

from eagle_project_paths import app_source_path

repo = Path(__file__).resolve().parents[1]
header_path = app_source_path('kexploit/pe/EagleIslandFrameReader.h')
old = subprocess.run(['git', 'show', f'd89b3675:{header_path}'], cwd=repo,
                     check=True, capture_output=True, text=True).stdout
current = (repo / header_path).read_text()
assert 'O_NONBLOCK' not in old and 'O_NONBLOCK' in current

source = r'''
#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <unistd.h>
#include "EagleIslandFrameReader.h"
int main(int argc, char **argv) { @autoreleasepool {
    int directoryFD = open(argv[1], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (directoryFD < 0) return 2;
    unsigned char expected[CC_SHA256_DIGEST_LENGTH] = {0};
    NSData *data = eagle_island_read_verified_frame(directoryFD, 1, expected);
    close(directoryFD);
    return data == nil ? 0 : 3;
} }
'''
with tempfile.TemporaryDirectory(prefix='eagle-island-fifo-') as scratch:
    root = Path(scratch)
    frames = root / 'frames'
    frames.mkdir()
    os.mkfifo(frames / 'frame01.png')
    src = root / 'Check.m'
    src.write_text(source)
    for label, value in [('old', old), ('current', current)]:
        include = root / label
        include.mkdir()
        (include / 'EagleIslandFrameReader.h').write_text(value)
        binary = root / label / 'check'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-framework', 'Foundation',
                        '-I', str(include), str(src), '-o', str(binary)], check=True, timeout=60)
        if label == 'old':
            try:
                subprocess.run([str(binary), str(frames)], check=True, timeout=2)
            except subprocess.TimeoutExpired:
                print('RED: historical Island reader blocked on FIFO', flush=True)
            else:
                raise AssertionError('Historical reader unexpectedly rejected FIFO without blocking')
        else:
            subprocess.run([str(binary), str(frames)], check=True, timeout=3)
            print('PASS: shared Island/Dock reader rejects FIFO without blocking', flush=True)
