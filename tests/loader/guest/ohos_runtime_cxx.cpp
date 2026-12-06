// SPDX-License-Identifier: MIT
static int destructed;

struct Probe {
    ~Probe() { ++destructed; }
};

[[gnu::noinline]] static void throwValue() {
    Probe cleanup;
    throw 37;
}

extern "C" int main() {
    try {
        throwValue();
    } catch (int value) {
        return value == 37 && destructed == 1 ? 0 : 1;
    }
    return 2;
}
