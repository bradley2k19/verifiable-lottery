// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Lottery} from "../src/Lottery.sol";

/// @dev Gives tests direct access to state changes.
contract LotteryHarness is Lottery {
    constructor(address initialOwner) Lottery(initialOwner) {}

    function exposedTransition(uint256 roundId, RoundState to) external {
        _transition(roundId, to);
    }
}

contract LotteryTest is Test {
    uint256 internal constant PRICE = 0.01 ether;
    uint256 internal constant START = 1_800_000_000;
    uint256 internal constant END = START + 1 days;

    address internal owner = makeAddr("owner");
    address internal player = makeAddr("player");
    LotteryHarness internal lottery;

    function setUp() public {
        vm.warp(START);
        lottery = new LotteryHarness(owner);
    }

    function _open(uint256 price, uint256 endTime) internal returns (uint256) {
        vm.prank(owner);
        return lottery.openRound(price, endTime);
    }

    /// @dev Opens a round and moves it to `state`.
    function _openInState(Lottery.RoundState state) internal returns (uint256 roundId) {
        roundId = _open(PRICE, END);
        if (state != Lottery.RoundState.OPEN) lottery.exposedTransition(roundId, state);
    }

    function _assertRound(uint256 roundId, uint256 price, uint256 endTime, Lottery.RoundState state) internal view {
        Lottery.Round memory round = lottery.getRound(roundId);
        assertEq(round.ticketPrice, price, "price");
        assertEq(round.endTime, endTime, "end time");
        assertEq(uint256(round.state), uint256(state), "state");
    }

    // Opening rounds

    function test_NoRoundExistsAfterDeployment() public view {
        assertEq(lottery.currentRoundId(), 0);
        assertEq(lottery.owner(), owner);
    }

    function test_OpenRound_StoresRulesAndEmitsEvent() public {
        vm.expectEmit(address(lottery));
        emit Lottery.RoundOpened(1, PRICE, END);
        uint256 roundId = _open(PRICE, END);

        assertEq(roundId, 1);
        assertEq(lottery.currentRoundId(), 1);
        _assertRound(1, PRICE, END, Lottery.RoundState.OPEN);
    }

    function test_OpenRound_NextRoundKeepsEarlierRound() public {
        _openInState(Lottery.RoundState.CLOSED);

        vm.expectEmit(address(lottery));
        emit Lottery.RoundOpened(2, PRICE * 2, END + 1 days);
        uint256 roundId = _open(PRICE * 2, END + 1 days);

        assertEq(roundId, 2);
        assertEq(lottery.currentRoundId(), 2);
        _assertRound(1, PRICE, END, Lottery.RoundState.CLOSED);
        _assertRound(2, PRICE * 2, END + 1 days, Lottery.RoundState.OPEN);
    }

    function test_OpenRound_RevertWhen_CallerIsNotOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, player));
        vm.prank(player);
        lottery.openRound(PRICE, END);
    }

    function test_OpenRound_RevertWhen_CurrentRoundIsOpen() public {
        _openInState(Lottery.RoundState.OPEN);
        vm.expectRevert(abi.encodeWithSelector(Lottery.CurrentRoundNotClosed.selector, 1, Lottery.RoundState.OPEN));
        _open(PRICE, END);
    }

    function test_OpenRound_RevertWhen_OpenRoundHasPassedItsEndTime() public {
        _openInState(Lottery.RoundState.OPEN);
        vm.warp(END + 1);
        vm.expectRevert(abi.encodeWithSelector(Lottery.CurrentRoundNotClosed.selector, 1, Lottery.RoundState.OPEN));
        _open(PRICE, END + 1 days);
    }

    function test_OpenRound_RevertWhen_CurrentRoundIsCalculating() public {
        _openInState(Lottery.RoundState.CALCULATING);
        vm.expectRevert(
            abi.encodeWithSelector(Lottery.CurrentRoundNotClosed.selector, 1, Lottery.RoundState.CALCULATING)
        );
        _open(PRICE, END);
    }

    function test_OpenRound_FailedAttemptLeavesCurrentRoundUnchanged() public {
        _openInState(Lottery.RoundState.OPEN);
        vm.prank(owner);
        try lottery.openRound(PRICE * 2, END + 1 days) {
            fail("second round opened");
        } catch {}
        assertEq(lottery.currentRoundId(), 1);
        _assertRound(1, PRICE, END, Lottery.RoundState.OPEN);
    }

    function test_OpenRound_RevertWhen_PriceIsZero() public {
        vm.expectRevert(Lottery.ZeroTicketPrice.selector);
        _open(0, END);
    }

    // End time limits

    function test_OpenRound_RevertWhen_EndTimeIsNow() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.EndTimeNotInFuture.selector, START, START));
        _open(PRICE, START);
    }

    function test_OpenRound_RevertWhen_EndTimeIsPast() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.EndTimeNotInFuture.selector, START - 1, START));
        _open(PRICE, START - 1);
    }

    function test_OpenRound_AcceptsOneSecondRound() public {
        _open(PRICE, START + 1);
        _assertRound(1, PRICE, START + 1, Lottery.RoundState.OPEN);
    }

    function test_MaxRoundDurationIsThirtyDays() public view {
        assertEq(lottery.MAX_ROUND_DURATION(), 2_592_000);
    }

    function test_OpenRound_AcceptsExactlyThirtyDays() public {
        _open(PRICE, START + 30 days);
        _assertRound(1, PRICE, START + 30 days, Lottery.RoundState.OPEN);
    }

    function test_OpenRound_RevertWhen_OneSecondOverThirtyDays() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundTooLong.selector, 30 days + 1, 30 days));
        _open(PRICE, START + 30 days + 1);
    }

    // Values that would not fit in a smaller type

    function test_OpenRound_StoresLargestPriceInFull() public {
        _open(type(uint256).max, END);
        _assertRound(1, type(uint256).max, END, Lottery.RoundState.OPEN);
    }

    /// @dev Each end time equals END if cut down to `bits` bits, so truncation would make it look valid.
    function test_OpenRound_RevertWhen_EndTimeWouldOnlyFitIfTruncated() public {
        uint256[5] memory bits = [uint256(32), 40, 64, 128, 255];
        for (uint256 i = 0; i < bits.length; ++i) {
            uint256 endTime = END + (uint256(1) << bits[i]);
            vm.expectRevert(abi.encodeWithSelector(Lottery.RoundTooLong.selector, endTime - START, 30 days));
            _open(PRICE, endTime);
        }
    }

    function testFuzz_OpenRound_StoresValidInputs(uint256 price, uint256 duration) public {
        price = bound(price, 1, type(uint256).max);
        duration = bound(duration, 1, 30 days);
        _open(price, START + duration);
        _assertRound(1, price, START + duration, Lottery.RoundState.OPEN);
    }

    function testFuzz_OpenRound_RevertWhen_EndTimeIsNotInFuture(uint256 endTime) public {
        endTime = bound(endTime, 0, START);
        vm.expectRevert(abi.encodeWithSelector(Lottery.EndTimeNotInFuture.selector, endTime, START));
        _open(PRICE, endTime);
    }

    function testFuzz_OpenRound_RevertWhen_RoundIsTooLong(uint256 endTime) public {
        endTime = bound(endTime, START + 30 days + 1, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundTooLong.selector, endTime - START, 30 days));
        _open(PRICE, endTime);
    }

    // Reading rounds

    function test_GetRound_RevertWhen_RoundDoesNotExist() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 0));
        lottery.getRound(0);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 1));
        lottery.getRound(1);

        _open(PRICE, END);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 0));
        lottery.getRound(0);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 2));
        lottery.getRound(2);
    }

    // State changes

    function test_Transition_OpenToCalculating() public {
        _checkAllowed(Lottery.RoundState.OPEN, Lottery.RoundState.CALCULATING);
    }

    function test_Transition_OpenToClosed() public {
        _checkAllowed(Lottery.RoundState.OPEN, Lottery.RoundState.CLOSED);
    }

    function test_Transition_CalculatingToClosed() public {
        _checkAllowed(Lottery.RoundState.CALCULATING, Lottery.RoundState.CLOSED);
    }

    function test_Transition_RevertWhen_OpenToOpen() public {
        _checkForbidden(Lottery.RoundState.OPEN, Lottery.RoundState.OPEN);
    }

    function test_Transition_RevertWhen_CalculatingToOpen() public {
        _checkForbidden(Lottery.RoundState.CALCULATING, Lottery.RoundState.OPEN);
    }

    function test_Transition_RevertWhen_CalculatingToCalculating() public {
        _checkForbidden(Lottery.RoundState.CALCULATING, Lottery.RoundState.CALCULATING);
    }

    function test_Transition_RevertWhen_ClosedToOpen() public {
        _checkForbidden(Lottery.RoundState.CLOSED, Lottery.RoundState.OPEN);
    }

    function test_Transition_RevertWhen_ClosedToCalculating() public {
        _checkForbidden(Lottery.RoundState.CLOSED, Lottery.RoundState.CALCULATING);
    }

    function test_Transition_RevertWhen_ClosedToClosed() public {
        _checkForbidden(Lottery.RoundState.CLOSED, Lottery.RoundState.CLOSED);
    }

    function test_Transition_RevertWhen_RoundDoesNotExist() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 1));
        lottery.exposedTransition(1, Lottery.RoundState.CLOSED);
    }

    function _checkAllowed(Lottery.RoundState from, Lottery.RoundState to) internal {
        uint256 roundId = _openInState(from);
        lottery.exposedTransition(roundId, to);
        _assertRound(roundId, PRICE, END, to);
    }

    function _checkForbidden(Lottery.RoundState from, Lottery.RoundState to) internal {
        uint256 roundId = _openInState(from);
        vm.expectRevert(abi.encodeWithSelector(Lottery.InvalidTransition.selector, roundId, from, to));
        lottery.exposedTransition(roundId, to);
        _assertRound(roundId, PRICE, END, from);
    }

    // Buying tickets

    function _buy(address buyer, uint256 roundId, uint256 payment) internal returns (uint256) {
        vm.deal(buyer, payment);
        vm.prank(buyer);
        return lottery.buyTicket{value: payment}(roundId);
    }

    function _pool(uint256 roundId) internal view returns (uint256) {
        return lottery.getRound(roundId).pool;
    }

    function _allTickets(uint256 roundId) internal view returns (address[] memory) {
        return lottery.getTicketOwners(roundId, 0, type(uint256).max);
    }

    function _assertNoSales(uint256 roundId) internal view {
        assertEq(_pool(roundId), 0, "pool");
        assertEq(lottery.getTicketCount(roundId), 0, "tickets");
        assertEq(address(lottery).balance, 0, "balance");
    }

    function test_BuyTicket_RecordsTicketAndEmitsEvent() public {
        _open(PRICE, END);
        _assertNoSales(1);

        vm.expectEmit(address(lottery));
        emit Lottery.TicketBought(1, 0, player);
        uint256 ticketIndex = _buy(player, 1, PRICE);

        assertEq(ticketIndex, 0);
        address[] memory tickets = _allTickets(1);
        assertEq(tickets.length, 1);
        assertEq(tickets[0], player);
        assertEq(_pool(1), PRICE);
        assertEq(address(lottery).balance, PRICE);
        _assertRound(1, PRICE, END, Lottery.RoundState.OPEN);
    }

    function test_BuyTicket_SeveralBuyersAndRepeatPurchasesKeepOrder() public {
        _open(PRICE, END);
        address other = makeAddr("other");
        address[4] memory buyers = [player, other, player, owner];
        for (uint256 i = 0; i < buyers.length; ++i) {
            vm.expectEmit(address(lottery));
            emit Lottery.TicketBought(1, i, buyers[i]);
            assertEq(_buy(buyers[i], 1, PRICE), i);
        }

        address[] memory tickets = _allTickets(1);
        assertEq(tickets.length, buyers.length);
        for (uint256 i = 0; i < buyers.length; ++i) {
            assertEq(tickets[i], buyers[i]);
        }
        assertEq(_pool(1), PRICE * 4);
        assertEq(address(lottery).balance, PRICE * 4);
    }

    function test_BuyTicket_AcceptedOneSecondBeforeEndTime() public {
        _open(PRICE, END);
        vm.warp(END - 1);
        assertEq(_buy(player, 1, PRICE), 0);
        assertEq(_pool(1), PRICE);
    }

    function test_BuyTicket_RevertWhen_ExactlyAtEndTime() public {
        _checkTooLate(END);
    }

    function test_BuyTicket_RevertWhen_OneSecondAfterEndTime() public {
        _checkTooLate(END + 1);
    }

    function _checkTooLate(uint256 time) internal {
        _open(PRICE, END);
        vm.warp(time);
        vm.expectRevert(abi.encodeWithSelector(Lottery.TicketSalesEnded.selector, 1, END));
        _buy(player, 1, PRICE);
        _assertNoSales(1);
    }

    function test_BuyTicket_RevertWhen_PaymentIsOneWeiLess() public {
        _checkWrongPayment(PRICE - 1);
    }

    function test_BuyTicket_RevertWhen_PaymentIsOneWeiMore() public {
        _checkWrongPayment(PRICE + 1);
    }

    function test_BuyTicket_RevertWhen_PaymentIsZero() public {
        _checkWrongPayment(0);
    }

    function _checkWrongPayment(uint256 payment) internal {
        _open(PRICE, END);
        vm.expectRevert(abi.encodeWithSelector(Lottery.IncorrectPayment.selector, payment, PRICE));
        _buy(player, 1, payment);
        _assertNoSales(1);
    }

    function test_BuyTicket_RevertWhen_RoundIsCalculating() public {
        _checkNotOpen(Lottery.RoundState.CALCULATING);
    }

    function test_BuyTicket_RevertWhen_RoundIsClosed() public {
        _checkNotOpen(Lottery.RoundState.CLOSED);
    }

    /// @dev Runs before the end time, so only the state can cause the revert.
    function _checkNotOpen(Lottery.RoundState state) internal {
        _openInState(state);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, state));
        _buy(player, 1, PRICE);
        _assertNoSales(1);
    }

    function test_BuyTicket_RevertWhen_RoundDoesNotExist() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 1));
        _buy(player, 1, PRICE);

        _open(PRICE, END);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 0));
        _buy(player, 0, PRICE);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 2));
        _buy(player, 2, PRICE);
        _assertNoSales(1);
    }

    function test_BuyTicket_DelayedPurchaseCannotJoinLaterRound() public {
        _openInState(Lottery.RoundState.CLOSED);
        _open(PRICE, END);

        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, Lottery.RoundState.CLOSED));
        _buy(player, 1, PRICE);
        _assertNoSales(1);
        _assertNoSales(2);
    }

    function test_BuyTicket_RoundsKeepSeparateTicketsAndPools() public {
        address other = makeAddr("other");
        _open(PRICE, END);
        _buy(player, 1, PRICE);
        _buy(player, 1, PRICE);
        lottery.exposedTransition(1, Lottery.RoundState.CLOSED);

        _open(PRICE * 3, END);
        assertEq(_buy(other, 2, PRICE * 3), 0);

        address[] memory first = _allTickets(1);
        address[] memory second = _allTickets(2);
        assertEq(first.length, 2);
        assertEq(first[0], player);
        assertEq(first[1], player);
        assertEq(second.length, 1);
        assertEq(second[0], other);
        assertEq(_pool(1), PRICE * 2);
        assertEq(_pool(2), PRICE * 3);
        assertEq(address(lottery).balance, PRICE * 5);
    }

    function test_PlainEthTransfersAndUnknownCallsRevert() public {
        _open(PRICE, END);
        vm.deal(player, PRICE * 2);

        vm.prank(player);
        (bool plainAccepted,) = address(lottery).call{value: PRICE}("");
        assertFalse(plainAccepted);

        vm.prank(player);
        (bool unknownAccepted,) = address(lottery).call{value: PRICE}(hex"deadbeef");
        assertFalse(unknownAccepted);

        assertEq(player.balance, PRICE * 2);
        _assertNoSales(1);
    }

    function test_ForcedEthDoesNotChangePool() public {
        _open(PRICE, END);
        _buy(player, 1, PRICE);
        vm.deal(address(lottery), address(lottery).balance + 5 ether);
        assertEq(_pool(1), PRICE);

        _buy(player, 1, PRICE);
        assertEq(_pool(1), PRICE * 2);
        assertEq(address(lottery).balance, PRICE * 2 + 5 ether);
    }

    /// @dev Starts at the second ticket, because the first also writes to empty storage.
    function test_BuyTicket_CostDoesNotGrowWithTicketsSold() public {
        _open(PRICE, END);
        _buy(player, 1, PRICE);
        uint256 secondTicketGas = _buyAndMeasureGas();
        for (uint256 i = 2; i < 499; ++i) {
            _buy(player, 1, PRICE);
        }
        uint256 lateTicketGas = _buyAndMeasureGas();

        assertEq(lottery.getTicketCount(1), 500);
        assertApproxEqAbs(lateTicketGas, secondTicketGas, 100);
    }

    function _buyAndMeasureGas() internal returns (uint256 used) {
        vm.deal(player, PRICE);
        vm.prank(player);
        uint256 gasBefore = gasleft();
        lottery.buyTicket{value: PRICE}(1);
        used = gasBefore - gasleft();
    }

    /// @dev Mixes valid and rejected purchases. The first five steps make sure every kind is used.
    function testFuzz_BuyTicket_PoolMatchesTicketsSold(uint256 price, uint256 seed) public {
        price = bound(price, 1, 1e30);
        _open(price, END);
        _buy(owner, 1, price);
        lottery.exposedTransition(1, Lottery.RoundState.CLOSED);
        _open(price, END);

        uint256 sold;
        for (uint256 step = 0; step < 40; ++step) {
            uint256 random = uint256(keccak256(abi.encode(seed, step)));
            uint256 kind = step < 5 ? step : random % 5;
            address buyer = address(uint160(0x10000 + (random >> 8) % 7));

            if (kind <= 1) {
                assertEq(_buy(buyer, 2, price), sold, "ticket index");
                ++sold;
                assertEq(lottery.getTicketOwner(2, sold - 1), buyer, "ticket owner");
            } else {
                _checkRejectedPurchase(kind, random >> 16, buyer, price);
            }

            assertEq(lottery.getTicketCount(2), sold, "tickets sold");
            assertEq(_pool(2), price * sold, "pool");
            assertEq(address(lottery).balance, price * (sold + 1), "balance");
        }
        assertEq(_pool(1), price, "earlier pool");
    }

    function _checkRejectedPurchase(uint256 kind, uint256 random, address buyer, uint256 price) internal {
        bytes32 before = _salesSnapshot();
        if (kind == 2) {
            uint256 payment = random % (price * 2 + 1);
            if (payment == price) payment = price + 1;
            vm.expectRevert(abi.encodeWithSelector(Lottery.IncorrectPayment.selector, payment, price));
            _buy(buyer, 2, payment);
        } else if (kind == 3) {
            uint256 wrongRound = random % 3;
            if (wrongRound == 2) wrongRound = 3;
            if (wrongRound == 1) {
                vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, Lottery.RoundState.CLOSED));
            } else {
                vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, wrongRound));
            }
            _buy(buyer, wrongRound, price);
        } else {
            vm.warp(END + random % 365 days);
            vm.expectRevert(abi.encodeWithSelector(Lottery.TicketSalesEnded.selector, 2, END));
            _buy(buyer, 2, price);
            vm.warp(START);
        }
        assertEq(_salesSnapshot(), before, "rejected purchase changed the lottery");
    }

    /// @dev Covers both rounds, both ticket lists and the contract balance.
    function _salesSnapshot() internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                lottery.getRound(1), lottery.getRound(2), _allTickets(1), _allTickets(2), address(lottery).balance
            )
        );
    }

    // Closing rounds

    /// @dev Opens round 1 and sells `ticketCount` tickets.
    function _openWithTickets(uint256 ticketCount) internal {
        _open(PRICE, END);
        for (uint256 i = 0; i < ticketCount; ++i) {
            _buy(player, 1, PRICE);
        }
    }

    function _assertState(uint256 roundId, Lottery.RoundState state) internal view {
        assertEq(uint256(lottery.getRound(roundId).state), uint256(state), "state");
    }

    /// @dev Checks that the call emitted exactly one event, with the given signature.
    function _assertOnlyEvent(bytes32 signature) internal view {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "number of events");
        assertEq(logs[0].topics[0], signature, "event");
        assertEq(uint256(logs[0].topics[1]), 1, "round ID");
    }

    function test_CloseRound_WithTicketsWaitsForDraw() public {
        _openWithTickets(3);
        vm.warp(END);
        vm.expectEmit(address(lottery));
        emit Lottery.DrawPending(1, 3, PRICE * 3);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CALCULATING);
    }

    function test_CloseRound_WithoutTicketsFinishesRound() public {
        _openWithTickets(0);
        vm.warp(END);
        vm.expectEmit(address(lottery));
        emit Lottery.EmptyRoundClosed(1);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CLOSED);
    }

    function test_CloseRound_EachOutcomeEmitsOnlyItsOwnEvent() public {
        uint256 beforeSales = vm.snapshotState();
        _openWithTickets(1);
        vm.warp(END);
        vm.recordLogs();
        lottery.closeRound(1);
        _assertOnlyEvent(Lottery.DrawPending.selector);

        vm.revertToState(beforeSales);
        _openWithTickets(0);
        vm.warp(END);
        vm.recordLogs();
        lottery.closeRound(1);
        _assertOnlyEvent(Lottery.EmptyRoundClosed.selector);
    }

    function test_CloseRound_RevertWhen_OneSecondBeforeEndTime() public {
        for (uint256 ticketCount = 0; ticketCount < 2; ++ticketCount) {
            uint256 snapshot = vm.snapshotState();
            _openWithTickets(ticketCount);
            vm.warp(END - 1);
            vm.expectRevert(abi.encodeWithSelector(Lottery.TicketSalesNotEnded.selector, 1, END));
            lottery.closeRound(1);
            _assertState(1, Lottery.RoundState.OPEN);
            vm.revertToState(snapshot);
        }
    }

    function test_CloseRound_AcceptedExactlyAtEndTime() public {
        _checkCloses(END);
    }

    function test_CloseRound_AcceptedOneSecondAfterEndTime() public {
        _checkCloses(END + 1);
    }

    function _checkCloses(uint256 time) internal {
        uint256 snapshot = vm.snapshotState();
        _openWithTickets(0);
        vm.warp(time);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CLOSED);

        vm.revertToState(snapshot);
        _openWithTickets(1);
        vm.warp(time);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CALCULATING);
    }

    function testFuzz_ExactlyOneOfBuyingAndClosingWorks(uint256 time, bool hasTickets) public {
        time = bound(time, START, END + 365 days);
        _openWithTickets(hasTickets ? 1 : 0);
        vm.warp(time);

        uint256 snapshot = vm.snapshotState();
        vm.deal(player, PRICE);
        vm.prank(player);
        (bool bought,) = address(lottery).call{value: PRICE}(abi.encodeCall(Lottery.buyTicket, (1)));
        vm.revertToState(snapshot);
        (bool closed,) = address(lottery).call(abi.encodeCall(Lottery.closeRound, (1)));

        assertEq(bought, time < END, "buying");
        assertEq(closed, time >= END, "closing");
    }

    function test_CloseRound_AnyoneCanCloseWithTickets() public {
        _checkAnyoneCanClose(1, Lottery.RoundState.CALCULATING);
    }

    function test_CloseRound_AnyoneCanCloseWithoutTickets() public {
        _checkAnyoneCanClose(0, Lottery.RoundState.CLOSED);
    }

    function _checkAnyoneCanClose(uint256 ticketCount, Lottery.RoundState expected) internal {
        address[3] memory callers = [owner, player, makeAddr("unrelated")];
        for (uint256 i = 0; i < callers.length; ++i) {
            uint256 snapshot = vm.snapshotState();
            _openWithTickets(ticketCount);
            vm.warp(END);
            vm.prank(callers[i]);
            lottery.closeRound(1);
            _assertState(1, expected);
            vm.revertToState(snapshot);
        }
    }

    function test_CloseRound_RevertWhen_RoundDoesNotExist() public {
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 1));
        lottery.closeRound(1);

        _openWithTickets(1);
        vm.warp(END);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 0));
        lottery.closeRound(0);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, 2));
        lottery.closeRound(2);
        _assertState(1, Lottery.RoundState.OPEN);
    }

    function test_CloseRound_RevertWhen_AlreadyCalculating() public {
        _openWithTickets(1);
        vm.warp(END);
        lottery.closeRound(1);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, Lottery.RoundState.CALCULATING));
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CALCULATING);
    }

    function test_CloseRound_RevertWhen_AlreadyClosed() public {
        _openWithTickets(0);
        vm.warp(END);
        lottery.closeRound(1);
        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, Lottery.RoundState.CLOSED));
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CLOSED);
    }

    function test_CloseRound_EarlierRoundCannotCloseCurrentRound() public {
        _openWithTickets(0);
        vm.warp(END);
        lottery.closeRound(1);
        _open(PRICE, END + 1 days);
        vm.warp(END + 1 days);

        vm.expectRevert(abi.encodeWithSelector(Lottery.RoundNotOpen.selector, 1, Lottery.RoundState.CLOSED));
        lottery.closeRound(1);
        _assertState(2, Lottery.RoundState.OPEN);
    }

    function test_CloseRound_ForcedEthDoesNotMakeEmptyRoundLookSold() public {
        _openWithTickets(0);
        vm.deal(address(lottery), PRICE * 3);
        vm.warp(END);
        vm.expectEmit(address(lottery));
        emit Lottery.EmptyRoundClosed(1);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CLOSED);
        assertEq(_pool(1), 0);
        assertEq(address(lottery).balance, PRICE * 3);
    }

    function testFuzz_CloseRound_ChangesOnlyTheState(uint256 ticketCount) public {
        ticketCount = bound(ticketCount, 0, 20);
        _openWithTickets(ticketCount);
        vm.warp(END);

        Lottery.Round memory expected = lottery.getRound(1);
        bytes32 ticketsBefore = keccak256(abi.encode(_allTickets(1)));
        uint256 balanceBefore = address(lottery).balance;

        lottery.closeRound(1);

        expected.state = ticketCount == 0 ? Lottery.RoundState.CLOSED : Lottery.RoundState.CALCULATING;
        assertEq(keccak256(abi.encode(lottery.getRound(1))), keccak256(abi.encode(expected)), "round");
        assertEq(keccak256(abi.encode(_allTickets(1))), ticketsBefore, "tickets");
        assertEq(address(lottery).balance, balanceBefore, "balance");
        assertEq(lottery.currentRoundId(), 1, "current round");
    }

    /// @dev Uses the real contract, so nothing depends on the test-only functions.
    function test_EmptyRound_OpenCloseAndOpenNextRound() public {
        Lottery real = new Lottery(owner);
        vm.prank(owner);
        assertEq(real.openRound(PRICE, END), 1);

        vm.warp(END);
        vm.prank(player);
        real.closeRound(1);
        assertEq(uint256(real.getRound(1).state), uint256(Lottery.RoundState.CLOSED));

        vm.prank(owner);
        assertEq(real.openRound(PRICE * 2, END + 1 days), 2);
        assertEq(real.currentRoundId(), 2);

        Lottery.Round memory next = real.getRound(2);
        assertEq(next.ticketPrice, PRICE * 2);
        assertEq(next.endTime, END + 1 days);
        assertEq(next.pool, 0);
        assertEq(uint256(next.state), uint256(Lottery.RoundState.OPEN));
    }

    // Reading tickets

    /// @dev Opens round 1 and sells five tickets to different buyers. Returns the expected owners.
    function _openWithFiveBuyers() internal returns (address[] memory buyers) {
        _open(PRICE, END);
        buyers = new address[](5);
        for (uint256 i = 0; i < buyers.length; ++i) {
            buyers[i] = address(uint160(0x20000 + i));
            _buy(buyers[i], 1, PRICE);
        }
    }

    /// @dev Checks a page against the expected owners, starting at `start`.
    function _assertPage(address[] memory page, address[] memory expected, uint256 start, uint256 size) internal pure {
        assertEq(page.length, size, "page size");
        for (uint256 i = 0; i < size; ++i) {
            assertEq(page[i], expected[start + i], "ticket owner");
        }
    }

    /// @dev Reads as an unrelated address, to show that no permission is needed.
    function _assertTicketsReadable(uint256 roundId, address[] memory expected) internal {
        vm.startPrank(makeAddr("unrelated"));
        assertEq(lottery.getTicketCount(roundId), expected.length, "ticket count");
        for (uint256 i = 0; i < expected.length; ++i) {
            assertEq(lottery.getTicketOwner(roundId, i), expected[i], "ticket owner");
        }
        _assertPage(lottery.getTicketOwners(roundId, 0, expected.length), expected, 0, expected.length);
        vm.stopPrank();
    }

    function test_ReadTickets_InEveryStateAndAfterNextRoundOpens() public {
        address[] memory buyers = _openWithFiveBuyers();
        _assertTicketsReadable(1, buyers);

        vm.warp(END);
        lottery.closeRound(1);
        _assertState(1, Lottery.RoundState.CALCULATING);
        _assertTicketsReadable(1, buyers);

        lottery.exposedTransition(1, Lottery.RoundState.CLOSED);
        _assertTicketsReadable(1, buyers);

        _open(PRICE, END + 1 days);
        _buy(player, 2, PRICE);
        address[] memory second = new address[](1);
        second[0] = player;
        _assertTicketsReadable(1, buyers);
        _assertTicketsReadable(2, second);
    }

    function test_ReadTickets_EmptyRound() public {
        _open(PRICE, END);
        _assertTicketsReadable(1, new address[](0));
        vm.expectRevert(abi.encodeWithSelector(Lottery.TicketDoesNotExist.selector, 1, 0));
        lottery.getTicketOwner(1, 0);
    }

    function test_ReadTickets_RevertWhen_RoundDoesNotExist() public {
        _openWithFiveBuyers();
        uint256[3] memory unknown = [uint256(0), 2, type(uint256).max];
        for (uint256 i = 0; i < unknown.length; ++i) {
            bytes memory expected = abi.encodeWithSelector(Lottery.RoundDoesNotExist.selector, unknown[i]);
            vm.expectRevert(expected);
            lottery.getTicketCount(unknown[i]);
            vm.expectRevert(expected);
            lottery.getTicketOwner(unknown[i], 0);
            vm.expectRevert(expected);
            lottery.getTicketOwners(unknown[i], 0, 1);
        }
    }

    function test_GetTicketOwner_RevertWhen_TicketDoesNotExist() public {
        _openWithFiveBuyers();
        uint256[2] memory unknown = [uint256(5), type(uint256).max];
        for (uint256 i = 0; i < unknown.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(Lottery.TicketDoesNotExist.selector, 1, unknown[i]));
            lottery.getTicketOwner(1, unknown[i]);
        }
    }

    function test_GetTicketOwners_LastPartialPage() public {
        address[] memory buyers = _openWithFiveBuyers();
        _assertPage(lottery.getTicketOwners(1, 0, 3), buyers, 0, 3);
        _assertPage(lottery.getTicketOwners(1, 3, 3), buyers, 3, 2);
    }

    function test_GetTicketOwners_StartPastEndIsEmpty() public {
        _openWithFiveBuyers();
        assertEq(lottery.getTicketOwners(1, 5, 1).length, 0);
        assertEq(lottery.getTicketOwners(1, 6, 1).length, 0);
        assertEq(lottery.getTicketOwners(1, type(uint256).max, 1).length, 0);
    }

    function test_GetTicketOwners_CountOfZeroIsEmpty() public {
        _openWithFiveBuyers();
        assertEq(lottery.getTicketOwners(1, 0, 0).length, 0);
        assertEq(lottery.getTicketOwners(1, 4, 0).length, 0);
    }

    function test_GetTicketOwners_MaximumCountReturnsTheRest() public {
        address[] memory buyers = _openWithFiveBuyers();
        _assertPage(lottery.getTicketOwners(1, 0, type(uint256).max), buyers, 0, 5);
        _assertPage(lottery.getTicketOwners(1, 2, type(uint256).max), buyers, 2, 3);
        _assertPage(lottery.getTicketOwners(1, 4, type(uint256).max), buyers, 4, 1);
    }

    function test_GetTicketOwners_MaximumStartAndCountIsEmpty() public {
        _openWithFiveBuyers();
        assertEq(lottery.getTicketOwners(1, type(uint256).max, type(uint256).max).length, 0);
    }

    function testFuzz_GetTicketOwners_JoinedPagesMatchSales(uint256 ticketCount, uint256 pageSize) public {
        ticketCount = bound(ticketCount, 0, 30);
        pageSize = bound(pageSize, 1, 35);
        _open(PRICE, END);
        address[] memory buyers = new address[](ticketCount);
        for (uint256 i = 0; i < ticketCount; ++i) {
            buyers[i] = address(uint160(0x20000 + i));
            _buy(buyers[i], 1, PRICE);
        }

        uint256 read;
        while (true) {
            address[] memory page = lottery.getTicketOwners(1, read, pageSize);
            if (page.length == 0) break;
            assertLe(page.length, pageSize);
            _assertPage(page, buyers, read, page.length);
            read += page.length;
        }
        assertEq(read, ticketCount);
    }

    // Ownership

    function test_RenounceOwnership_AlwaysReverts() public {
        address[2] memory callers = [owner, player];
        for (uint256 i = 0; i < callers.length; ++i) {
            vm.expectRevert(Lottery.RenounceOwnershipDisabled.selector);
            vm.prank(callers[i]);
            lottery.renounceOwnership();
        }
        assertEq(lottery.owner(), owner);
    }

    function test_TransferOwnership_NeedsAcceptance() public {
        address newOwner = makeAddr("newOwner");
        vm.prank(owner);
        lottery.transferOwnership(newOwner);
        assertEq(lottery.owner(), owner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, newOwner));
        vm.prank(newOwner);
        lottery.openRound(PRICE, END);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, player));
        vm.prank(player);
        lottery.acceptOwnership();

        vm.prank(newOwner);
        lottery.acceptOwnership();
        assertEq(lottery.owner(), newOwner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, owner));
        vm.prank(owner);
        lottery.openRound(PRICE, END);

        vm.prank(newOwner);
        assertEq(lottery.openRound(PRICE, END), 1);
    }
}
