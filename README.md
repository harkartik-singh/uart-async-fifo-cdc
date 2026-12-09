# UART Bridge Across Clock Domains (Verilog, Async FIFO, CDC)

A UART receiver in one clock domain, a UART transmitter in an unrelated second clock domain, and a gray-code asynchronous FIFO between them. Written in Verilog, verified with SystemVerilog testbenches (scoreboards, assertions, functional coverage), and constrained and timed in AMD Vivado and Intel Quartus.

![RTL](https://img.shields.io/badge/RTL-Verilog-blue) ![TB](https://img.shields.io/badge/TB-SystemVerilog-green) ![Tools](https://img.shields.io/badge/Tools-Vivado%20%7C%20Quartus%20%7C%20Questa-lightgrey)

## Design

```mermaid
flowchart LR
    RX(["rx pin<br/>(async)"]) --> S1["2-FF<br/>sync"] --> URX["uart_rx"]
    URX -->|"wdata, winc"| FIFO
    subgraph FIFO["async_fifo (16 x 8)"]
      direction TB
      W["write ptr<br/>(gray)"] -->|"2-FF sync"| R["read ptr<br/>(gray)"]
      R -->|"2-FF sync"| W
    end
    FIFO -->|"rdata, rinc"| UTX["uart_tx"] --> TX(["tx pin"])
    classDef a fill:#dbeafe,stroke:#1d4ed8
    classDef b fill:#dcfce7,stroke:#15803d
    class S1,URX a
    class UTX b
```

| | |
|---|---|
| clk_a (blue) | 100 MHz: rx synchronizer, UART receiver, FIFO write side |
| clk_b (green) | 75 MHz, unrelated to clk_a: FIFO read side, UART transmitter |
| UART format | 8N1, LSB first, 115200 baud by default (parameter) |
| FIFO | 16 entries x 8 bits, first-word fall-through |
| Status | `overflow` (byte dropped, FIFO full), `frame_err` (bad stop bit), both sticky |

### Clock-domain crossings

| Crossing | Technique | File |
|---|---|---|
| `rx` pin → clk_a | 2-FF synchronizer, reset value 1 (idle line) | `uart_rx.v`, `sync_2ff.v` |
| FIFO write pointer → clk_b, read pointer → clk_a | Gray-code pointers (one bit changes per step) + 2-FF synchronizers | `async_fifo.v` |
| `arst_n` → each domain | Reset synchronizer: asynchronous assert, synchronous de-assert | `rst_sync.v` |
| FIFO memory → clk_b | Safe by construction: an entry becomes visible to the reader only after its pointer has been synchronized (2+ clk_b cycles later) | `async_fifo.v` |

Full and empty are computed from a pointer that is 2 cycles stale, so they're **pessimistic**: the FIFO may report full or empty for a cycle or two longer than strictly necessary, but can never overflow or underflow.

## Verification

Two SystemVerilog testbenches, run in Siemens Questa.

**`tb_async_fifo.sv`: FIFO stress test.** Unrelated 100 MHz and 58.8 MHz clocks; resets released at different times; phases that fill to full, drain to empty, then run fast-writer/slow-reader, slow-writer/fast-reader and random traffic.
- Scoreboard: a queue model checks every read for data and order, and flags any write accepted while full or read accepted while empty
- Assertions: each gray pointer changes at most one bit per clock, correct reset state, no X on `rdata` while not empty
- Coverage: full, empty, write-while-full, read-while-empty, fill levels (empty → full), pointer wrap-around

**`tb_uart_bridge.sv`: end to end.** A UART driver task sends frames on `rx`; a monitor decodes `tx`; a scoreboard compares the streams. Corner bytes (00, FF, 55, AA, 01, 80), 200 random bytes with random gaps, a 40-byte back-to-back burst, and a frame with a bad stop bit, which must be dropped and set `frame_err`.

The testbenches were checked against deliberately broken designs. Each one is caught:

| Bug injected | Caught by |
|---|---|
| Synchronizing binary instead of gray pointers | gray-pointer assertions, overflow/underflow and data checks |
| Wrong bits compared for `wfull` | overflow and data checks |
| UART transmitter sends MSB first | end-to-end scoreboard |

### Results

| Test | Result (Siemens Questa 2025.2) |
|---|---|
| `tb_async_fifo` | **PASS**: 2499 writes / 2499 reads, 0 errors, write and read coverage 100% / 100% |
| `tb_uart_bridge` | **PASS**: 247 / 247 bytes received in order, bad frame dropped with `frame_err` set, no overflow, 0 errors |

![FIFO test summary](docs/images/sim_async_fifo.png)

![UART bridge test summary](docs/images/sim_uart_bridge.png)

## Implementation and timing

Constraints define the two clocks, bound every clk_a ↔ clk_b crossing with `set_max_delay -datapath_only` (Vivado) or `set_net_delay` (Quartus), and false-path the asynchronous inputs and slow outputs. Comments in `constraints/` explain each line.

Results from Vivado 2018.3, post-route, Artix-7 `xc7a35tcpg236-1`:

| | Result |
|---|---|
| Timing | **All user-specified timing constraints met**: setup WNS +5.927 ns, hold WHS +0.037 ns, 0 failing endpoints |
| Per clock | clk_a (100 MHz): +5.927 / +0.037 ns; clk_b (75 MHz): +8.983 / +0.122 ns (setup / hold) |
| Crossings | clk_a → clk_b +7.597 ns, clk_b → clk_a +8.853 ns against the 10 ns `set_max_delay -datapath_only` |
| Constraint coverage | `check_timing`: 0 unconstrained endpoints; the only untimed ports are the intentional false paths (`arst_n`, `rx`, outputs) |
| Utilization | 84 LUTs (76 logic + 8 as distributed RAM for the FIFO), 105 flip-flops, 0 block RAM, 0 DSP, 2 BUFG |

![Vivado timing summary](docs/images/vivado_timing.png)

**CDC report.** Every crossing was recognised as synchronized. None is unsafe or unknown:

![Vivado CDC report](docs/images/vivado_cdc.png)

| ID | Count | What it is | Why it's expected |
|---|---|---|---|
| CDC-3 (Info) | 3 | 1-bit synchronizers (`rx` pin, pointer MSBs) | Standard 2-FF synchronizers with `ASYNC_REG` |
| CDC-9 (Info) | 2 | Reset synchronizers, one per domain | Asynchronous assert, synchronous release |
| CDC-6 (Warning) | 2 | Multi-bit buses through synchronizers (the FIFO pointers) | Vivado can't tell a bus is gray-coded, so it asks you to confirm. Here it is gray-coded (one bit changes per step, checked by an assertion in simulation), and its routing delay is bounded by `set_max_delay -datapath_only` |
| CDC-15 (Warning) | 8 | Clock-enable controlled crossing: FIFO memory → `uart_tx` shift register | The FIFO's data path. The reader only loads a word after its write pointer has been synchronized, so the memory output is stable for 2+ clk_b cycles when it is captured |

![Vivado utilization](docs/images/vivado_utilization.png)

## Repository layout

```
rtl/             sync_2ff.v, rst_sync.v, async_fifo.v, uart_rx.v, uart_tx.v, uart_bridge_top.v
tb/              tb_async_fifo.sv, tb_uart_bridge.sv
constraints/     uart_bridge.xdc (Vivado), uart_bridge.sdc (Quartus)
scripts/         run_vivado.tcl   synthesis + implementation + reports
eda_playground/  design.sv (all RTL in one file) + the two testbenches
docs/images/     results screenshots
```

## How to run

**Simulation (EDA Playground, free):** Siemens Questa, SystemVerilog. Paste `eda_playground/design.sv` into the Design pane and one of the testbenches into the Testbench pane, then click Run.

**Vivado:** *Tools → Run Tcl Script…* → `scripts/run_vivado.tcl`. Reports go to `reports/`.

**Quartus:** create a project with the files in `rtl/`, top `uart_bridge_top`, add `constraints/uart_bridge.sdc`, compile, then open TimeQuest.
