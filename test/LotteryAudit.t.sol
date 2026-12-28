// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Lottery} from "../src/Lottery.sol";

/// @notice Rebuilds rounds from emitted events alone, then compares them with the read functions.
/// @dev Uses the real contract, because an auditor only has public data.
contract LotteryAuditTest is Test {
    struct RebuiltRound {
        uint256 ticketPrice;
        uint256 endTime;
        address[] owners;
        Lottery.RoundState state;
    }

    uint256 internal constant START = 1_800_000_000;
    uint256 internal constant FIRST_PRICE = 0.01 ether;
    uint256 internal constant FIRST_END = START + 1 days;
    uint256 internal constant SECOND_PRICE = 0.025 ether;
    uint256 internal constant SECOND_END = START + 3 days;

    address internal owner = makeAddr("owner");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    Lottery internal lottery;
    uint256 internal rebuiltCount;
    mapping(uint256 roundId => RebuiltRound) internal rebuilt;

    function setUp() public {
        vm.warp(START);
        lottery = new Lottery(owner);
    }

    function test_RoundsCanBeRebuiltFromEventsAlone() public {
        vm.recordLogs();
        _playEmptyRoundThenRoundWithTickets();
        _rebuild(vm.getRecordedLogs());

        // Known values, so the test cannot pass if events and read functions share a mistake.
        assertEq(rebuiltCount, 2);
        assertEq(rebuilt[1].ticketPrice, FIRST_PRICE);
        assertEq(rebuilt[1].endTime, FIRST_END);
        assertEq(rebuilt[1].owners.length, 0);
        assertEq(uint256(rebuilt[1].state), uint256(Lottery.RoundState.CLOSED));
        assertEq(rebuilt[2].ticketPrice, SECOND_PRICE);
        assertEq(rebuilt[2].endTime, SECOND_END);
        assertEq(rebuilt[2].owners.length, 4);
        assertEq(rebuilt[2].owners[0], alice);
        assertEq(rebuilt[2].owners[1], bob);
        assertEq(rebuilt[2].owners[2], alice);
        assertEq(rebuilt[2].owners[3], carol);
        assertEq(uint256(rebuilt[2].state), uint256(Lottery.RoundState.CALCULATING));

        assertEq(lottery.currentRoundId(), rebuiltCount);
        _compareWithReadFunctions(1);
        _compareWithReadFunctions(2);
    }

    function _playEmptyRoundThenRoundWithTickets() internal {
        vm.prank(owner);
        lottery.openRound(FIRST_PRICE, FIRST_END);
        vm.warp(FIRST_END);
        lottery.closeRound(1);

        vm.prank(owner);
        lottery.openRound(SECOND_PRICE, SECOND_END);
        _buy(alice);
        _buy(bob);
        _buy(alice);
        _buy(carol);
        vm.warp(SECOND_END);
        lottery.closeRound(2);
    }

    function _buy(address buyer) internal {
        vm.deal(buyer, SECOND_PRICE);
        vm.prank(buyer);
        lottery.buyTicket{value: SECOND_PRICE}(2);
    }

    /// @dev Reads nothing from the contract. An unknown event fails, so new events must be added here.
    function _rebuild(Vm.Log[] memory logs) internal {
        for (uint256 i = 0; i < logs.length; ++i) {
            assertEq(logs[i].emitter, address(lottery), "emitter");
            bytes32 signature = logs[i].topics[0];
            uint256 roundId = uint256(logs[i].topics[1]);
            RebuiltRound storage round = rebuilt[roundId];

            if (signature == Lottery.RoundOpened.selector) {
                assertEq(roundId, ++rebuiltCount, "round order");
                (round.ticketPrice, round.endTime) = abi.decode(logs[i].data, (uint256, uint256));
                round.state = Lottery.RoundState.OPEN;
            } else if (signature == Lottery.TicketBought.selector) {
                assertEq(abi.decode(logs[i].data, (uint256)), round.owners.length, "ticket order");
                round.owners.push(address(uint160(uint256(logs[i].topics[2]))));
            } else if (signature == Lottery.DrawPending.selector) {
                (uint256 ticketCount, uint256 pool) = abi.decode(logs[i].data, (uint256, uint256));
                assertEq(ticketCount, round.owners.length, "announced ticket count");
                assertEq(pool, round.ticketPrice * round.owners.length, "announced pool");
                round.state = Lottery.RoundState.CALCULATING;
            } else if (signature == Lottery.EmptyRoundClosed.selector) {
                assertEq(round.owners.length, 0, "empty round has tickets");
                round.state = Lottery.RoundState.CLOSED;
            } else {
                fail("unknown event");
            }
        }
    }

    function _compareWithReadFunctions(uint256 roundId) internal view {
        RebuiltRound storage expected = rebuilt[roundId];
        Lottery.Round memory actual = lottery.getRound(roundId);
        uint256 ticketCount = expected.owners.length;

        assertEq(actual.ticketPrice, expected.ticketPrice, "price");
        assertEq(actual.endTime, expected.endTime, "end time");
        assertEq(actual.pool, expected.ticketPrice * ticketCount, "pool");
        assertEq(uint256(actual.state), uint256(expected.state), "state");
        assertEq(lottery.getTicketCount(roundId), ticketCount, "ticket count");

        address[] memory owners = lottery.getTicketOwners(roundId, 0, ticketCount);
        assertEq(owners.length, ticketCount, "owners");
        for (uint256 i = 0; i < ticketCount; ++i) {
            assertEq(owners[i], expected.owners[i], "owner in page");
            assertEq(lottery.getTicketOwner(roundId, i), expected.owners[i], "owner");
        }
    }
}
