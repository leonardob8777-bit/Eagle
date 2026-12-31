#!/usr/bin/env python3
"""Check the actual shared icon-outline header from C and Swift.

Requires macOS/Xcode command-line tools. Uses temporary command-line binaries
only: no app, simulator, raster rendering, preferences, device or network.
The constants describe Eagle's preview contract, not an exact native iOS mask.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HEADER = ROOT / 'EagleSources/EagleAdapters/Appearance/EagleIconOutlineGeometry.h'
SIZES = [(edge, edge) for edge in range(36, 101)] + [
    (46, 60), (60, 46), (60, 76), (76, 60), (36, 100), (100, 36),
    (59.5, 60.25), (100, 99.5),
]
C_SOURCE = r'''
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include "EagleIconOutlineGeometry.h"

static void close_value(CGFloat actual, CGFloat expected) {
    assert(isfinite(actual) && isfinite(expected));
    assert(fabs(actual - expected) <= fmax(1.0, fabs(expected)) * 1e-12);
}
static void same(EagleIconOutlineGeometry a, EagleIconOutlineGeometry b) {
    close_value(a.scale, b.scale);
    close_value(a.outset, b.outset);
    close_value(a.borderWidth, b.borderWidth);
    close_value(a.baseCornerRadius, b.baseCornerRadius);
    close_value(a.outerCornerRadius, b.outerCornerRadius);
}
int main(void) {
    const CGSize sizes[] = {SIZES};
    const CGFloat outsets[] = {1.5, 2.0, 2.5};
    const CGFloat widths[] = {1.25, 1.85, 2.45};
    const int defaults[] = {INT_MIN, -1, 0, 4, INT_MAX};
    const CGSize invalid[] = {
        {0,0}, {0,60}, {60,0}, {-1,60}, {60,-1}, {-36,-60},
        {NAN,60}, {60,NAN}, {INFINITY,60}, {60,INFINITY},
        {-INFINITY,60}, {60,-INFINITY}
    };
    unsigned valid_count = 0, default_count = 0, invalid_count = 0;
    for (size_t s = 0; s < sizeof(sizes) / sizeof(sizes[0]); ++s) {
        const CGSize size = sizes[s];
        const CGFloat edge = fmin(size.width, size.height);
        const CGFloat scale = edge / 60.0;
        const CGFloat base = edge * 0.235;
        close_value(EagleIconOutlineBaseRadius(size), base);
        for (int intensity = 1; intensity <= 3; ++intensity) {
            EagleIconOutlineGeometry g = EagleIconOutlineGeometryMake(size, intensity);
            close_value(g.scale, scale);
            close_value(g.outset, outsets[intensity - 1] * scale);
            close_value(g.borderWidth, widths[intensity - 1] * scale);
            close_value(g.baseCornerRadius, base);
            close_value(g.outerCornerRadius, base + outsets[intensity - 1] * scale);
            close_value(g.outerCornerRadius, g.baseCornerRadius + g.outset);
            assert(g.outset >= g.borderWidth && g.borderWidth > 0);
            same(g, EagleIconOutlineGeometryMake(CGSizeMake(size.height, size.width), intensity));
            ++valid_count;
        }
        for (size_t i = 0; i < sizeof(defaults) / sizeof(defaults[0]); ++i) {
            same(EagleIconOutlineGeometryMake(size, defaults[i]), EagleIconOutlineGeometryMake(size, 2));
            ++default_count;
        }
    }
    for (size_t s = 0; s < sizeof(invalid) / sizeof(invalid[0]); ++s) {
        close_value(EagleIconOutlineBaseRadius(invalid[s]), 0);
        for (int intensity = -1; intensity <= 4; ++intensity) {
            EagleIconOutlineGeometry zero = {0};
            same(EagleIconOutlineGeometryMake(invalid[s], intensity), zero);
            ++invalid_count;
        }
    }
    printf("PASS C11: actual header, %u valid/symmetric geometries, %u normal-intensity defaults, %u invalid sizes\n",
           valid_count, default_count, invalid_count);
}
'''
SWIFT_SOURCE = r'''
import CoreGraphics

func closeValue(_ actual: CGFloat, _ expected: CGFloat) {
    precondition(actual.isFinite && expected.isFinite)
    precondition(abs(actual - expected) <= max(1, abs(expected)) * 1e-12)
}
func same(_ a: EagleIconOutlineGeometry, _ b: EagleIconOutlineGeometry) {
    closeValue(a.scale, b.scale)
    closeValue(a.outset, b.outset)
    closeValue(a.borderWidth, b.borderWidth)
    closeValue(a.baseCornerRadius, b.baseCornerRadius)
    closeValue(a.outerCornerRadius, b.outerCornerRadius)
}
@main struct Checks {
    static func main() {
        let sizes: [CGSize] = [SIZES]
        let outsets: [CGFloat] = [1.5, 2, 2.5]
        let widths: [CGFloat] = [1.25, 1.85, 2.45]
        let defaults: [Int32] = [.min, -1, 0, 4, .max]
        let invalid: [CGSize] = [
            .zero, .init(width: 0, height: 60), .init(width: 60, height: 0),
            .init(width: -1, height: 60), .init(width: 60, height: -1), .init(width: -36, height: -60),
            .init(width: CGFloat.nan, height: 60), .init(width: 60, height: CGFloat.nan),
            .init(width: CGFloat.infinity, height: 60), .init(width: 60, height: CGFloat.infinity),
            .init(width: -CGFloat.infinity, height: 60), .init(width: 60, height: -CGFloat.infinity),
        ]
        var validCount = 0, defaultCount = 0, invalidCount = 0
        for size in sizes {
            let edge = min(size.width, size.height), scale = edge / 60, base = edge * 0.235
            closeValue(EagleIconOutlineBaseRadius(size), base)
            for intensity in 1...3 {
                let g = EagleIconOutlineGeometryMake(size, Int32(intensity))
                closeValue(g.scale, scale)
                closeValue(g.outset, outsets[intensity - 1] * scale)
                closeValue(g.borderWidth, widths[intensity - 1] * scale)
                closeValue(g.baseCornerRadius, base)
                closeValue(g.outerCornerRadius, base + outsets[intensity - 1] * scale)
                closeValue(g.outerCornerRadius, g.baseCornerRadius + g.outset)
                precondition(g.outset >= g.borderWidth && g.borderWidth > 0)
                same(g, EagleIconOutlineGeometryMake(.init(width: size.height, height: size.width), Int32(intensity)))
                validCount += 1
            }
            for intensity in defaults {
                same(EagleIconOutlineGeometryMake(size, intensity), EagleIconOutlineGeometryMake(size, 2))
                defaultCount += 1
            }
        }
        for size in invalid {
            closeValue(EagleIconOutlineBaseRadius(size), 0)
            for intensity: Int32 in -1...4 {
                same(EagleIconOutlineGeometryMake(size, intensity), EagleIconOutlineGeometry())
                invalidCount += 1
            }
        }
        print("PASS Swift6: actual C-header import, \(validCount) valid/symmetric geometries, \(defaultCount) normal-intensity defaults, \(invalidCount) invalid sizes")
    }
}
'''


def main():
    with tempfile.TemporaryDirectory(prefix='eagle-icon-outline-geometry-') as temporary:
        work = Path(temporary)
        c_file, swift_file = work / 'Checks.c', work / 'Checks.swift'
        c_file.write_text(C_SOURCE.replace('SIZES', ','.join(f'{{{w},{h}}}' for w, h in SIZES)))
        swift_file.write_text(SWIFT_SOURCE.replace('SIZES', ','.join(f'.init(width:{w},height:{h})' for w, h in SIZES)))
        c_binary, swift_binary = work / 'c-checks', work / 'swift-checks'
        subprocess.run(['xcrun', '--sdk', 'macosx', 'clang', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
                        '-I', str(HEADER.parent), str(c_file), '-framework', 'CoreGraphics', '-o', str(c_binary)],
                       check=True, timeout=60)
        subprocess.run([str(c_binary)], check=True, timeout=30)
        subprocess.run(['xcrun', '--sdk', 'macosx', 'swiftc', '-swift-version', '6', '-O',
                        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
                        '-import-objc-header', str(HEADER), str(swift_file), '-o', str(swift_binary)],
                       check=True, timeout=60)
        subprocess.run([str(swift_binary)], check=True, timeout=30)


if __name__ == '__main__':
    main()
