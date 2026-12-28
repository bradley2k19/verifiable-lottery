Closes #

## Summary

<!-- What changed, and why. -->

## How it was tested

<!-- Commands run, tests added, and their results. -->

## Requirement impact

<!-- Say how each one is affected, or "none". -->

- R1 Unpredictable:
- R2 Unbiasable:
- R3 Verifiable:
- R4 Fixed rules:
- R5 Guaranteed payout:

## Security checklist

<!-- Tick what you checked. Write "n/a" next to anything that does not apply. -->

- [ ] No secrets, keys or private RPC URLs are included
- [ ] Every state-changing function has the right caller and round state checks
- [ ] State is updated before any external call
- [ ] The VRF callback cannot revert for a valid request and does not loop over tickets
- [ ] Nobody can change the coordinator, price or end time during a round
- [ ] Nothing targets Ethereum mainnet
