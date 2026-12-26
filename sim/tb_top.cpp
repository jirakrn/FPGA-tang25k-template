#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>

#include "Vtop.h"
#include "verilated.h"
#include "verilated_fst_c.h"

namespace {

uint64_t g_time = 0;

void tick(Vtop* top, VerilatedFstC* tfp) {
    top->clk = 0;
    top->eval();
    tfp->dump(g_time++);

    top->clk = 1;
    top->eval();
    tfp->dump(g_time++);
}

#ifdef SIM_DEBUG
constexpr int kClksPerBit = SIM_DBG_CLK_FREQ_HZ / SIM_DBG_BAUD_RATE;

void uart_send_byte(Vtop* top, VerilatedFstC* tfp, uint8_t b) {
    top->uart_rx = 0;
    for (int i = 0; i < kClksPerBit; ++i) tick(top, tfp);

    for (int bit = 0; bit < 8; ++bit) {
        top->uart_rx = (b >> bit) & 1U;
        for (int i = 0; i < kClksPerBit; ++i) tick(top, tfp);
    }

    top->uart_rx = 1;
    for (int i = 0; i < kClksPerBit; ++i) tick(top, tfp);
}

bool uart_recv_byte(Vtop* top, VerilatedFstC* tfp, uint8_t& out, int timeout_clks) {
    int waited = 0;
    while (top->uart_tx != 0) {
        tick(top, tfp);
        if (++waited > timeout_clks) return false;
    }

    for (int i = 0; i < kClksPerBit / 2; ++i) tick(top, tfp);
    if (top->uart_tx != 0) return false;

    uint8_t val = 0;
    for (int bit = 0; bit < 8; ++bit) {
        for (int i = 0; i < kClksPerBit; ++i) tick(top, tfp);
        val |= static_cast<uint8_t>(top->uart_tx & 1U) << bit;
    }

    for (int i = 0; i < kClksPerBit; ++i) tick(top, tfp);
    if (top->uart_tx != 1) return false;

    out = val;
    return true;
}

std::string uart_cmd(Vtop* top, VerilatedFstC* tfp, const std::string& cmd) {
    for (char ch : cmd) {
        uart_send_byte(top, tfp, static_cast<uint8_t>(ch));
    }
    uart_send_byte(top, tfp, '\n');

    std::string resp;
    while (true) {
        uint8_t rx = 0;
        if (!uart_recv_byte(top, tfp, rx, kClksPerBit * 30)) {
            std::cerr << "FAIL: UART timeout waiting for reply to '" << cmd << "'\n";
            std::exit(EXIT_FAILURE);
        }
        if (rx == '\n') break;
        resp.push_back(static_cast<char>(rx));
    }
    return resp;
}

void expect_eq(const std::string& label, const std::string& got, const std::string& want) {
    if (got != want) {
        std::cerr << "FAIL: " << label << ": got '" << got << "', want '" << want << "'\n";
        std::exit(EXIT_FAILURE);
    }
    std::cout << "PASS: " << label << " -> " << got << '\n';
}
#endif

} // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);

    auto top = std::make_unique<Vtop>();
    auto tfp = std::make_unique<VerilatedFstC>();
    top->trace(tfp.get(), 99);
    tfp->open("build/wave.fst");

#ifdef SIM_DEBUG
    top->uart_rx = 1;
#endif

    // Wait through 16-cycle power-on reset hold
    for (int i = 0; i < 16; ++i) {
        tick(top.get(), tfp.get());
    }

    // 1. Verify autonomous blink behavior
    const uint64_t half_period = SIM_HALF_PERIOD;
    const uint64_t cycles = half_period * 4 + 2;

    uint64_t toggles = 0;
    uint8_t prev_led = top->led;

    for (uint64_t i = 0; i < cycles; ++i) {
        tick(top.get(), tfp.get());
        if (top->led != prev_led) {
            ++toggles;
            std::cout << "Cycle " << i << ": led -> " << static_cast<int>(top->led) << '\n';
            prev_led = top->led;
        }
    }

    if (toggles != 4) {
        std::cerr << "FAIL: expected 4 LED toggles, got " << toggles << '\n';
        return EXIT_FAILURE;
    }
    std::cout << "PASS: blink observed " << toggles << " toggles (HALF_PERIOD=" << half_period << ")\n";

#ifdef SIM_DEBUG
    // 2. Verify universal UART debug bridge
    expect_eq("R 00 (design_id)",   uart_cmd(top.get(), tfp.get(), "R 00"), "424C4E4B");
    expect_eq("R 01 (version)",     uart_cmd(top.get(), tfp.get(), "R 01"), "00010000");
    expect_eq("W 06 DEADBEEF",      uart_cmd(top.get(), tfp.get(), "W 06 DEADBEEF"), "OK");
    expect_eq("R 06 (scratch)",     uart_cmd(top.get(), tfp.get(), "R 06"), "DEADBEEF");
    expect_eq("W 03 3 (force on)",  uart_cmd(top.get(), tfp.get(), "W 03 3"), "OK");
    if (top->led != 1) {
        std::cerr << "FAIL: expected LED forced to 1 via register 0x03\n";
        return EXIT_FAILURE;
    }
    expect_eq("W 03 2 (force off)", uart_cmd(top.get(), tfp.get(), "W 03 2"), "OK");
    if (top->led != 0) {
        std::cerr << "FAIL: expected LED forced to 0 via register 0x03\n";
        return EXIT_FAILURE;
    }
    expect_eq("W 03 0 (release)",   uart_cmd(top.get(), tfp.get(), "W 03 0"), "OK");
    expect_eq("Bad cmd",            uart_cmd(top.get(), tfp.get(), "Z 99"), "ERR");
    std::cout << "PASS: UART debug bridge protocol verified\n";
#endif

    tfp->close();
    return EXIT_SUCCESS;
}
