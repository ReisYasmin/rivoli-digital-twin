# Fast Router — Rivoli Digital Twin

**A closed-loop IoT + Digital Twin service that manages congestion on a synthetic Paris corridor, without pushing traffic into residential streets.**

![Python](https://img.shields.io/badge/Python-3.9%2B-3776AB?logo=python&logoColor=white)
![SUMO](https://img.shields.io/badge/SUMO-TraCI-2E7D32)
![Streamlit](https://img.shields.io/badge/Streamlit-dashboard-FF4B4B?logo=streamlit&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-blue)

![Dashboard replaying one afternoon: Rivoli congests, the VMS diverts part of the traffic, the map recovers](docs/img/dashboard.gif)

*Replay of one synthetic Saturday afternoon (SUMO run, medium residential penalty): Rue de Rivoli congests near the Louvre, the Variable Message Sign (VMS) at Concorde switches on, part of the traffic is split between the quais and the residential route, and the corridor recovers.*

Team project for the course *Internet of Things and Digital Twins* (Prof. Roberto Minerva), Master's programme in Data Science and Network Intelligence, Télécom SudParis — Institut Polytechnique de Paris, 2026.
**Team:** Yasmin Reis · Florian Massard · Misato Kanayama

---

## Results (SUMO, same synthetic demand for every run)

| Run | Mean trip time | Total time spent | Trips through the residential route |
|---|---:|---:|---:|
| No control | 8.7 min | 337.6 veh·h | 0 |
| Twin, residential penalty 0.2 (low) | 5.4 min | 209.5 veh·h | 58 (2.5 %) |
| Twin, residential penalty 0.5 (medium) | **5.5 min** | **211.1 veh·h (−37 %)** | **32 (1.4 %)** |
| Twin, residential penalty 0.8 (high) | 5.5 min | 211.4 veh·h | 15 (0.6 %) |
| Twin 0.5, sensor S-A2 offline 15:30–16:10 | 5.5 min | 211.5 veh·h | 130 (5.6 %) |
| Tourist surge +45 % (15:00–15:20), no control → twin | 13.6 → 5.7 min | 553.1 → 233.2 veh·h | 0 → 55 (2.3 %) |

A higher residential penalty protects the residential streets at almost no cost in travel time. The sensor-failure run shows the main weakness of the design (see [Limitations](#limitations-and-lessons-learned)).

## The problem

When a main road saturates during a short demand peak, the jam migrates: drivers look for other routes, and part of the traffic ends up in residential streets that were not built for it. Fast Router senses the corridor, keeps a live state of each road segment in a Digital Twin, and acts with **explicit, explainable rules**: longer green phases where queues build up, and a VMS that spreads part of the traffic over the alternatives with a tunable penalty for residential streets.

The corridor is synthetic and only *inspired by* the geometry around Rue de Rivoli (Concorde → Châtelet, with the quais and Rue Saint-Honoré as alternatives). In reality, Rue de Rivoli has been reserved for cyclists, pedestrians and authorised vehicles since 2020.

## How it works

The system runs in **one-minute control cycles**: sense → update the twin → decide → act → sense the effect of the action.

```mermaid
flowchart LR
    SIM["Traffic simulator<br/>SUMO via TraCI<br/>or Python car-following model"]
    subgraph IOT["IoT layer"]
        SEN["Sensor simulator<br/>7 speed sensors + 3 queue detectors<br/>12 samples of 5 s, 1 message per minute"]
        BUS["Message broker<br/>MQTT-style topics, in-memory"]
    end
    subgraph DT["Digital Twin core"]
        ING["Observation ingestor"] --> INF["Inference and uncertainty"] --> EST["Traffic state estimator<br/>load index, travel time,<br/>red light or congestion"]
    end
    subgraph TM["Traffic management"]
        RULE["Rule engine"] --> TLC["Traffic-light controller (R1)"]
        RULE --> VMS["VMS controller (R2, R3)"]
        RULE --> RT["Route cost, residential penalty,<br/>logit split"]
    end
    DB[("SQLite<br/>every message, state,<br/>decision and KPI")]
    UI["Streamlit dashboard<br/>replay of stored runs"]

    SIM -- "speed, queue, signal state (every 5 s)" --> SEN
    SEN -- "paris/rivoli/SEG/speed<br/>paris/rivoli/SEG/detector" --> BUS
    BUS --> ING
    EST -- "twin/state" --> BUS
    BUS -- "twin/state" --> RULE
    TLC -- "green extension" --> SIM
    RT -- "route choice of departing cars" --> SIM
    DT --> DB
    TM --> DB
    DB --> UI
```

### One control cycle

```mermaid
sequenceDiagram
    participant SIM as Simulator (SUMO)
    participant SEN as Sensors
    participant BUS as Broker
    participant DT as Twin core
    participant TM as Traffic management
    loop every 5 s
        SEN->>SIM: read speed, queue and signal state
    end
    SEN->>BUS: 7 speed + 3 detector messages + cycle tick
    BUS->>DT: messages of the minute
    DT->>DT: validate, infer missing values, load index, red-light check
    DT->>BUS: twin/state
    BUS->>TM: twin/state
    TM->>SIM: green extension (R1), VMS on/off and route split (R2, R3)
    Note over SIM: the next minute of traffic reflects the actions
```

### Decision rules

| Mechanism | Rule |
|---|---|
| Edge aggregation | each sensor averages 12 samples of 5 s and publishes once per minute (about 1 KB/min for the whole corridor) |
| Load index (from speed only) | λ = 2 (1 − v / v_free), Greenshields model; congested if λ > 0.80 |
| Red light or congestion? | on a signalised segment, λ > 0.8 with more than 40 % red time and a queue below 50 % is attributed to the signal |
| R1 — signal extension | queue > 80 % → green + min(15, 5 + 10·(q − 0.8)/0.2) s from the next 90 s cycle; back to base below 50 %; the cross phase always keeps ≥ 6 s |
| R2 / R3 — VMS | switched on in the same cycle as the congestion, shows the travel time of the three routes; off after 2 min below λ = 0.70 |
| Route cost | (travel time + uncertainty margin) × (1 + s·R), with s ∈ {0.2, 0.5, 0.8} and R = 1 for the residential route |
| Split | 15–55 % of the traffic diverted, shared between the quais and the residential route with a logit model (θ = 0.6) |
| Sensor failure | missing or invalid message → speed inferred from a previous synthetic Saturday, confidence 0.6, extra route cost, one confirmation cycle before activating the VMS |

In the vocabulary of the course, this is a **state-centric Digital Twin** (DT = f(S, M, D): the corridor, the road network model with the rules, and the one-minute data) with a **rule-based, prescriptive** behaviour and no forecasting.

## Quick start

Requires Python 3.9+. Commands are for macOS / Linux; on Windows use `.venv\Scripts\activate`.

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

# 1. Open the dashboard on the stored runs (no simulator needed)
streamlit run dashboard.py

# 2. Regenerate the 7 standard runs with the built-in Python simulator (a few seconds)
python main.py

# 3. Same runs with SUMO (about 1 minute; needs SUMO, see below)
python main.py --sumo

# One scenario with every decision printed live
python main.py --single --res high --echo
python main.py --single --fail A2@15:30-16:10 --surge 15:20 --echo
```

`main.py` overwrites `data/rivoli_twin.db` and `data/csv/`. The stored database was generated with `python main.py --sumo`.

**Installing SUMO.** On Linux, Windows and Apple-silicon Macs with macOS 15 or later, `pip install eclipse-sumo` installs `sumo` and `netconvert` inside the virtual environment. Otherwise, use the official installer from the [SUMO downloads page](https://sumo.dlr.de/docs/Downloads.php) and make sure `sumo` is on your `PATH`. After editing the network files, rebuild it with `sumo_network/build_network.sh` (or `build_network.bat` on Windows).

**Standard runs:** no control; twin with low, medium and high residential penalty; twin medium with sensor S-A2 offline from 15:30 to 16:10; no control and twin medium with a +45 % surge from 15:00 to 15:20. All runs use seed 7 for the demand, so the comparison between control and no control is fair and reproducible.

`trace_flow.py` writes two standalone HTML animations of the message flow between components (built with the Python simulator).

## Repository structure

```
rivoli_twin/
  config.py               road network, signal plans, constants
  scenario_generator.py   synthetic demand, surges, sensor failures, baseline profiles
  traffic_simulator.py    lightweight car-following model (stand-in for SUMO)
  simulation_bridge.py    LocalSimulationBridge / SumoSimulationBridge (TraCI)
  sensors.py              speed sensors and queue detectors
  broker.py               in-memory publish/subscribe with MQTT topics and wildcards
  twin_core.py            Digital Twin core (ingestor, inference, state estimator)
  traffic_management.py   rule engine, signal control, routing, VMS
  storage.py              SQLite schema and CSV export
  system.py               wiring of one run and KPI evaluation
sumo_network/             SUMO network, routes, detectors and config
data/                     stored runs (SQLite + CSV)
docs/                     C4 level-4 class diagrams, verification log, images
main.py                   run the experiments
dashboard.py              Streamlit replay dashboard
trace_flow.py             HTML animation of the message flow
```

## Data

All data is synthetic: a Saturday from 14:00 to 18:00 with a corridor demand of about 430 vehicles/hour and a tourist peak of about 970 vehicles/hour at 15:45. The database stores the static network, the demand, the baseline speed profiles, every sensor message, every twin state, every decision with its costs and probabilities, every command and the KPIs per minute. KPIs are read from the simulator, not from the sensors, so the evaluation does not depend on the quality of the twin.

## Limitations and lessons learned

- **Sensor failure:** with sensor S-A2 offline, residential trips were four times higher. The inferred values come from an uncontrolled Saturday, when Rivoli was more congested, so the twin over-estimates congestion while it is acting. Inferring from neighbouring sensors would be the next step.
- **VMS stability:** the VMS switched on and off several times during the peak; the 0.80 / 0.70 hysteresis is not enough.
- **R1 in SUMO:** the queue at the Louvre signal reached at most 79 %, so the green extension never triggered in SUMO (it does with the Python simulator, up to 55 s of green).
- **Synthetic data, assumed parameters:** thresholds, compliance (70 %) and θ are assumptions, not calibrated values. One seed per scenario.
- **No live MQTT:** the broker is in-memory with the same topics; a Mosquitto adapter is not implemented. Runs are generated in advance and replayed, which keeps the demonstration reproducible.

The most useful lesson came from verification: the first SUMO results looked plausible while the controller was actually extending the green of the wrong street. We only found it by reading back the state of the traffic light after each command. A Digital Twin is only as good as its correspondence with the physical system. The problems we found and fixed are listed in [docs/CHANGES.md](docs/CHANGES.md).

## How we worked, and use of AI

The problem, the users, the three testable requirements, the scope and the parameter choices were defined by the team. Most of the code was generated with AI assistants (Claude and ChatGPT) from this specification. Our work was the design decisions, the review of the generated code and the verification of the results by running them in two simulators.

## Team

- **Yasmin Reis**
- **Florian Massard**
- **Misato Kanayama**

Supervised by Prof. Roberto Minerva, Télécom SudParis — Institut Polytechnique de Paris.

## License

[MIT](LICENSE)
