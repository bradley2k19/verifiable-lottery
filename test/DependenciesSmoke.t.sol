// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @dev Exists only to compile OpenZeppelin's guard with the project settings.
contract GuardedHarness is ReentrancyGuard {
    function ping() external nonReentrant returns (bool) {
        return true;
    }
}

/// @notice Proves that the pinned dependencies compile and deploy. It contains no lottery logic.
contract DependenciesSmokeTest is Test {
    uint96 internal constant BASE_FEE = 0.1 ether;
    uint96 internal constant GAS_PRICE = 1 gwei;
    int256 internal constant WEI_PER_UNIT_LINK = 4e15;

    function test_CoordinatorMockDeploysAndFundsSubscription() public {
        VRFCoordinatorV2_5Mock coordinator = new VRFCoordinatorV2_5Mock(BASE_FEE, GAS_PRICE, WEI_PER_UNIT_LINK);
        assertEq(coordinator.i_base_fee(), BASE_FEE);

        uint256 subscriptionId = coordinator.createSubscription();
        coordinator.fundSubscription(subscriptionId, 100 ether);

        (uint96 balance,,, address owner,) = coordinator.getSubscription(subscriptionId);
        assertEq(balance, 100 ether);
        assertEq(owner, address(this));
    }

    function test_ReentrancyGuardCompiles() public {
        assertTrue(new GuardedHarness().ping());
    }
}
