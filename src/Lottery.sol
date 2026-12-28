// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.39;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @title Verifiable lottery
/// @notice Runs one lottery round at a time. The rules of a round are fixed when it opens.
contract Lottery is Ownable2Step {
    enum RoundState {
        OPEN,
        CALCULATING,
        CLOSED
    }

    /// @dev Values keep their full width, so no input can be silently truncated.
    struct Round {
        uint256 ticketPrice;
        uint256 endTime;
        RoundState state;
    }

    /// @notice The longest a round can last. It stops a mistyped end time from locking the lottery.
    uint256 public constant MAX_ROUND_DURATION = 30 days;

    /// @notice ID of the latest round, or 0 if no round has been opened. The first round is 1.
    uint256 public currentRoundId;

    mapping(uint256 roundId => Round) private _rounds;

    event RoundOpened(uint256 indexed roundId, uint256 ticketPrice, uint256 endTime);

    error CurrentRoundNotClosed(uint256 roundId, RoundState state);
    error ZeroTicketPrice();
    error EndTimeNotInFuture(uint256 endTime, uint256 currentTime);
    error RoundTooLong(uint256 duration, uint256 maxDuration);
    error RoundDoesNotExist(uint256 roundId);
    error InvalidTransition(uint256 roundId, RoundState from, RoundState to);
    error RenounceOwnershipDisabled();

    constructor(address initialOwner) Ownable(initialOwner) {}

    /// @notice Opens a new round. The price and end time cannot change afterwards.
    /// @param ticketPrice Exact price of one ticket, in wei.
    /// @param endTime Unix timestamp at which ticket sales end.
    /// @return roundId ID of the new round.
    function openRound(uint256 ticketPrice, uint256 endTime) external onlyOwner returns (uint256 roundId) {
        uint256 previousId = currentRoundId;
        if (previousId != 0) {
            RoundState previousState = _rounds[previousId].state;
            if (previousState != RoundState.CLOSED) revert CurrentRoundNotClosed(previousId, previousState);
        }
        if (ticketPrice == 0) revert ZeroTicketPrice();
        if (endTime <= block.timestamp) revert EndTimeNotInFuture(endTime, block.timestamp);
        uint256 duration = endTime - block.timestamp;
        if (duration > MAX_ROUND_DURATION) revert RoundTooLong(duration, MAX_ROUND_DURATION);

        roundId = previousId + 1;
        currentRoundId = roundId;
        _rounds[roundId] = Round({ticketPrice: ticketPrice, endTime: endTime, state: RoundState.OPEN});

        emit RoundOpened(roundId, ticketPrice, endTime);
    }

    /// @notice Returns a past or current round.
    /// @dev Reverts for an unknown ID, because an empty record would look like an open round.
    function getRound(uint256 roundId) external view returns (Round memory) {
        return _existingRound(roundId);
    }

    /// @notice Always reverts. Only the owner can open rounds, so renouncing would end the lottery permanently.
    function renounceOwnership() public pure override {
        revert RenounceOwnershipDisabled();
    }

    /// @dev The only place where the state of an existing round changes. A closed round is final.
    function _transition(uint256 roundId, RoundState to) internal {
        Round storage round = _existingRound(roundId);
        RoundState from = round.state;
        bool allowed = (from == RoundState.OPEN && to != RoundState.OPEN)
            || (from == RoundState.CALCULATING && to == RoundState.CLOSED);
        if (!allowed) revert InvalidTransition(roundId, from, to);
        round.state = to;
    }

    function _existingRound(uint256 roundId) private view returns (Round storage) {
        if (roundId == 0 || roundId > currentRoundId) revert RoundDoesNotExist(roundId);
        return _rounds[roundId];
    }
}
