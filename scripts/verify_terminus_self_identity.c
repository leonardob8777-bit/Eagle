#include "EagleTerminusSelfIdentityCore.h"

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct { uint64_t address, value; } Word;
typedef struct {
    Word words[16];
    size_t count;
    uint64_t failAddress;
} Fixture;

static void Add(Fixture *fixture, uint64_t address, uint64_t value) {
    assert(fixture->count < sizeof(fixture->words) / sizeof(fixture->words[0]));
    fixture->words[fixture->count++] = (Word){address, value};
}

static int Read(uint64_t address, uint64_t *value, void *context) {
    Fixture *fixture = context;
    if (address == fixture->failAddress) return -4;
    for (size_t index = 0; index < fixture->count; index++) {
        if (fixture->words[index].address == address) {
            *value = fixture->words[index].value;
            return 0;
        }
    }
    return -3;
}

static uint64_t RawPointer(uint64_t canonical) {
    return (canonical & UINT64_C(0x7fffffffff)) |
           UINT64_C(0x1234000000000000);
}

static Fixture ValidFixture(uint64_t staticDescriptor, uint64_t slide) {
    Fixture fixture = {0};
    const uint64_t table = UINT64_C(0xfffffff00d000000);
    const uint64_t selfProc = UINT64_C(0xfffffff00d100000);
    const uint64_t procRO = UINT64_C(0xfffffff00d110000);
    const uint64_t task = UINT64_C(0xfffffff00d120000);
    const uint64_t map = UINT64_C(0xfffffff00d130000);
    const uint64_t pmap = UINT64_C(0xfffffff00d140000);
    const uint64_t rootVA = UINT64_C(0xfffffff00d200000);
    const uint64_t descriptor =
        (table & ~UINT64_C(0x00ff000000000000)) | (UINT64_C(48) << 48);
    // PID 4242 hashes to bucket 0x8b3b with the exact 24B156 mixer.
    const uint64_t bucket = table + UINT64_C(0x8b3b) * 8;
    Add(&fixture, staticDescriptor + slide, descriptor);
    Add(&fixture, bucket, RawPointer(selfProc + 0xa0));
    Add(&fixture, selfProc + 0x60, 4242);
    Add(&fixture, selfProc + 0x18, RawPointer(procRO));
    Add(&fixture, procRO + 0x8, RawPointer(task));
    Add(&fixture, task + 0x28, RawPointer(map));
    Add(&fixture, map + 0x58, RawPointer(pmap));
    Add(&fixture, pmap, RawPointer(rootVA));
    Add(&fixture, pmap + 0x8, UINT64_C(0x2000000));
    return fixture;
}

static void CheckRoute(EagleTerminusSelfProfile profile,
                       uint64_t staticDescriptor) {
    const uint64_t slide = 0x200000;
    Fixture fixture = ValidFixture(staticDescriptor, slide);
    EagleTerminusSelfIdentityProof proof =
        EagleTerminusResolveSelfIdentity24B156(
            profile, slide, 4242, Read, &fixture);
    assert(proof.status == EagleTerminusSelfIdentityOK);
    assert(proof.selfProc == UINT64_C(0xfffffff00d100000));
    assert(proof.selfTask == UINT64_C(0xfffffff00d120000));
    assert(proof.readCount == 9);

    fixture.failAddress = UINT64_C(0xfffffff00d120028);
    proof = EagleTerminusResolveSelfIdentity24B156(
        profile, slide, 4242, Read, &fixture);
    assert(proof.status == EagleTerminusSelfIdentityReadFailed);
    assert(strcmp(proof.stage, "task-map") == 0);
    assert(proof.nativeStatus == -4);
    assert(proof.selfProc == 0 && proof.selfTask == 0);
    fixture.failAddress = 0;

    for (size_t i = 0; i < fixture.count; i++) {
        if (fixture.words[i].address == UINT64_C(0xfffffff00d100060))
            fixture.words[i].value = 9999;
    }
    Add(&fixture, UINT64_C(0xfffffff00d1000a0), 0);
    // A wrong PID cannot publish a proc/task even when the pointer chain
    // behind that process is otherwise plausible.
    proof = EagleTerminusResolveSelfIdentity24B156(
        profile, slide, 4242, Read, &fixture);
    assert(proof.status == EagleTerminusSelfIdentityPIDNotFound);
    assert(proof.selfProc == 0 && proof.selfTask == 0);

    fixture = ValidFixture(staticDescriptor, slide);
    for (size_t i = 0; i < fixture.count; i++) {
        if (fixture.words[i].address == UINT64_C(0xfffffff00d100018))
            fixture.words[i].value = 0;
    }
    proof = EagleTerminusResolveSelfIdentity24B156(
        profile, slide, 4242, Read, &fixture);
    assert(proof.status == EagleTerminusSelfIdentityInvalidPointer);
    assert(strcmp(proof.stage, "proc-ro") == 0);
    assert(proof.selfProc == 0 && proof.selfTask == 0);
}

int main(void) {
    assert(EagleTerminusSelfProfileForTarget("iPad16,1", "24B156") ==
           EagleTerminusSelfProfileIPad16_1_24B156);
    assert(EagleTerminusSelfProfileForTarget("iPhone12,8", "24B156") ==
           EagleTerminusSelfProfileIPhone12_8_24B156);
    assert(EagleTerminusSelfProfileForTarget("iPhone16,2", "24A446") ==
           EagleTerminusSelfProfileIPhone16_2_24A446);
    assert(EagleTerminusSelfProfileForTarget("iPhone16,2", "24B156") ==
           EagleTerminusSelfProfileNone);
    assert(EagleTerminusSelfProfileForTarget("iPhone12,8", "24A446") ==
           EagleTerminusSelfProfileNone);
    assert(EagleTerminusSelfProfileForTarget("iPhone12,1", "24B156") ==
           EagleTerminusSelfProfileNone);
    CheckRoute(EagleTerminusSelfProfileIPad16_1_24B156,
               UINT64_C(0xfffffff00b4642e8));
    CheckRoute(EagleTerminusSelfProfileIPhone12_8_24B156,
               UINT64_C(0xfffffff00acff058));
    CheckRoute(EagleTerminusSelfProfileIPhone16_2_24A446,
               UINT64_C(0xfffffff00b3a4208));
    puts("PASS: exact 24B156 + PR15 24A446 self proc/task proof and checked failures");
    return 0;
}
