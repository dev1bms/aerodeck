# Security policy

AeroDeck sends commands to aircraft. A flaw that lets anything other than the pilot's own action reach the flight
controller is a safety problem, not only a security one.

## Reporting

Please report privately through GitHub: **Security → Report a vulnerability** on this repository (private
vulnerability reporting). Do not open a public issue. You will get an answer within seven days.

Especially welcome: a way to make `OutboundGate` (core/Sources/AeroDeckCore/MAVLink/Outbound.swift) approve bytes it
should refuse; a flight permit or safety-write permit that outlives its run or its minute; a cut or landing rule that
can be skipped; secrets written to logs or exports.

## Supported versions

Only the latest Developer Preview on `main`.

## Scope notes

- The link is the local Wi-Fi of the bridge. DroneBridge's own web interface and its security are upstream's.
- MAVLink 2 signing is not used yet (see the backlog); treat the bridge's network as trusted only if you control it.
