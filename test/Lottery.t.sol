// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Lottery} from "../src/Lottery.sol";

/// @dev Exposes the internal state change, which no public function uses yet.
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
