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
        uint256 pool;
        RoundState state;
    }

    /// @notice The longest a round can last. It stops a mistyped end time from locking the lottery.
    uint256 public constant MAX_ROUND_DURATION = 30 days;

    /// @notice ID of the latest round, or 0 if no round has been opened. The first round is 1.
    uint256 public currentRoundId;

    mapping(uint256 roundId => Round) private _rounds;

    /// @dev Ticket owners by ticket index, starting at 0.
    mapping(uint256 roundId => address[]) private _tickets;

    event RoundOpened(uint256 indexed roundId, uint256 ticketPrice, uint256 endTime);
    event TicketBought(uint256 indexed roundId, uint256 ticketIndex, address indexed buyer);

    /// @notice Ticket sales have ended, but the winner is not drawn yet. The round is not finished.
    event DrawPending(uint256 indexed roundId, uint256 ticketCount, uint256 pool);

    /// @notice The round is finished. Nobody bought a ticket, so there is no draw and no winner.
    event EmptyRoundClosed(uint256 indexed roundId);

    error CurrentRoundNotClosed(uint256 roundId, RoundState state);
    error ZeroTicketPrice();
    error EndTimeNotInFuture(uint256 endTime, uint256 currentTime);
    error RoundTooLong(uint256 duration, uint256 maxDuration);
    error RoundDoesNotExist(uint256 roundId);
    error TicketDoesNotExist(uint256 roundId, uint256 ticketIndex);
    error RoundNotOpen(uint256 roundId, RoundState state);
    error TicketSalesEnded(uint256 roundId, uint256 endTime);
    error TicketSalesNotEnded(uint256 roundId, uint256 endTime);
    error IncorrectPayment(uint256 sent, uint256 ticketPrice);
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
        _rounds[roundId] = Round({ticketPrice: ticketPrice, endTime: endTime, pool: 0, state: RoundState.OPEN});

        emit RoundOpened(roundId, ticketPrice, endTime);
    }

    /// @notice Buys one ticket for the exact ticket price.
    /// @param roundId Round to buy into. A delayed transaction reverts instead of joining a later round.
    /// @return ticketIndex Position of the ticket in the round, starting at 0.
    function buyTicket(uint256 roundId) external payable returns (uint256 ticketIndex) {
        Round storage round = _existingRound(roundId);
        if (round.state != RoundState.OPEN) revert RoundNotOpen(roundId, round.state);
        if (block.timestamp >= round.endTime) revert TicketSalesEnded(roundId, round.endTime);
        if (msg.value != round.ticketPrice) revert IncorrectPayment(msg.value, round.ticketPrice);

        address[] storage tickets = _tickets[roundId];
        ticketIndex = tickets.length;
        tickets.push(msg.sender);
        // Counted here because the contract balance can also hold forced ETH and unclaimed prizes.
        round.pool += msg.value;

        emit TicketBought(roundId, ticketIndex, msg.sender);
    }

    /// @notice Ends a round once its end time is reached. Anyone can call it, so the owner cannot stall a draw.
    /// @dev A round with tickets waits for its draw in CALCULATING. An empty round goes straight to CLOSED.
    /// @param roundId Round to close.
    function closeRound(uint256 roundId) external {
        Round storage round = _existingRound(roundId);
        if (round.state != RoundState.OPEN) revert RoundNotOpen(roundId, round.state);
        if (block.timestamp < round.endTime) revert TicketSalesNotEnded(roundId, round.endTime);

        // The ticket list decides this, because the contract balance can also hold other ETH.
        uint256 ticketCount = _tickets[roundId].length;
        if (ticketCount == 0) {
            _transition(roundId, RoundState.CLOSED);
            emit EmptyRoundClosed(roundId);
        } else {
            _transition(roundId, RoundState.CALCULATING);
            emit DrawPending(roundId, ticketCount, round.pool);
        }
    }

    /// @notice Returns a past or current round.
    /// @dev Reverts for an unknown ID, because an empty record would look like an open round.
    function getRound(uint256 roundId) external view returns (Round memory) {
        return _existingRound(roundId);
    }

    /// @notice Returns the number of tickets sold in a round.
    function getTicketCount(uint256 roundId) external view returns (uint256) {
        _existingRound(roundId);
        return _tickets[roundId].length;
    }

    /// @notice Returns the owner of one ticket.
    /// @param ticketIndex Position of the ticket in the round, starting at 0.
    function getTicketOwner(uint256 roundId, uint256 ticketIndex) external view returns (address) {
        _existingRound(roundId);
        address[] storage tickets = _tickets[roundId];
        if (ticketIndex >= tickets.length) revert TicketDoesNotExist(roundId, ticketIndex);
        return tickets[ticketIndex];
    }

    /// @notice Returns one page of ticket owners, in ticket order.
    /// @dev Returns fewer than `count` owners on the last page, and none if `start` is past the end.
    /// @param start Index of the first ticket to return.
    /// @param count Largest number of owners to return.
    function getTicketOwners(uint256 roundId, uint256 start, uint256 count)
        external
        view
        returns (address[] memory owners)
    {
        _existingRound(roundId);
        address[] storage tickets = _tickets[roundId];
        uint256 total = tickets.length;
        if (start >= total) return owners;

        // Compares sizes instead of adding start and count, which could overflow.
        uint256 available = total - start;
        uint256 size = count < available ? count : available;
        owners = new address[](size);
        for (uint256 i = 0; i < size; ++i) {
            owners[i] = tickets[start + i];
        }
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
