// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../contracts/RedEnvelopeVRF.sol";
import "../contracts/mocks/MockVRFV2PlusWrapper.sol";

contract RedEnvelopeVRFTest is Test {
    RedEnvelopeVRF public red;
    MockVRFV2PlusWrapper public wrapper;

    address public owner;
    address public user1;
    address public user2;
    address public user3;

    uint256 constant MIN_TOP_BPS = 1000; // 10%
    uint32 constant CALLBACK_GAS = 300_000;
    uint16 constant REQUEST_CONFIRMATIONS = 3;

    event Deposited(address indexed from, uint256 amount);
    event ParticipantSet(uint256 indexed userId, address wallet);
    event DrawRequested(uint256 indexed requestId, uint256 participantCount);
    event Allocation(
        uint256 indexed requestId,
        uint256 indexed userId,
        address indexed wallet,
        uint256 amount,
        bool success
    );
    event DrawFulfilled(uint256 indexed requestId);
    event WithdrawLeftover(address indexed to, uint256 amount);

    function setUp() public {
        owner = address(this);
        user1 = makeAddr("user1");
        user2 = makeAddr("user2");
        user3 = makeAddr("user3");
        wrapper = new MockVRFV2PlusWrapper();
        red = new RedEnvelopeVRF(address(wrapper), MIN_TOP_BPS, CALLBACK_GAS, REQUEST_CONFIRMATIONS);
    }

    function test_Deposit_AnyAddressCanDeposit() public {
        vm.deal(user1, 10 ether);
        vm.prank(user1);
        vm.expectEmit(true, true, true, true);
        emit Deposited(user1, 5 ether);
        red.deposit{value: 5 ether}();
        assertEq(address(red).balance, 5 ether);
    }

    function test_Receive_AcceptsEth() public {
        vm.deal(user1, 10 ether);
        vm.prank(user1);
        (bool ok,) = address(red).call{value: 3 ether}("");
        assertTrue(ok);
        assertEq(address(red).balance, 3 ether);
    }

    function test_SetParticipants_OnlyOwner_EOAOnly() public {
        uint256[] memory userIds = new uint256[](2);
        userIds[0] = 1;
        userIds[1] = 2;
        address[] memory wallets = new address[](2);
        wallets[0] = user1;
        wallets[1] = user2;

        red.setParticipants(userIds, wallets);
        assertEq(red.participants(1), user1);
        assertEq(red.participants(2), user2);
        assertEq(red.getParticipantCount(), 2);
    }

    function test_SetParticipants_RejectContract() public {
        address contractAddr = address(new MockVRFV2PlusWrapper());
        uint256[] memory userIds = new uint256[](1);
        userIds[0] = 1;
        address[] memory wallets = new address[](1);
        wallets[0] = contractAddr;
        vm.expectRevert(RedEnvelopeVRF.OnlyEOA.selector);
        red.setParticipants(userIds, wallets);
    }

    function test_SetParticipants_OnlyOwner() public {
        uint256[] memory userIds = new uint256[](1);
        userIds[0] = 1;
        address[] memory wallets = new address[](1);
        wallets[0] = user1;
        vm.prank(user1);
        vm.expectRevert(); // OnlyOwner / NotOwner from ConfirmedOwner
        red.setParticipants(userIds, wallets);
    }

    function test_RequestDraw_WhenDrawInProgress_RevertOnSetParticipants() public {
        uint256[] memory userIds = new uint256[](1);
        userIds[0] = 1;
        address[] memory wallets = new address[](1);
        wallets[0] = user1;
        red.setParticipants(userIds, wallets);
        vm.deal(address(red), 1 ether);
        red.requestDraw();
        assertTrue(red.drawInProgress());

        uint256[] memory userIds2 = new uint256[](1);
        userIds2[0] = 2;
        address[] memory wallets2 = new address[](1);
        wallets2[0] = user2;
        vm.expectRevert(RedEnvelopeVRF.DrawInProgress.selector);
        red.setParticipants(userIds2, wallets2);
    }

    function test_FullFlow_RequestDraw_ThenFulfill_AllocationEvents() public {
        uint256[] memory userIds = new uint256[](3);
        userIds[0] = 101;
        userIds[1] = 102;
        userIds[2] = 103;
        address[] memory wallets = new address[](3);
        wallets[0] = user1;
        wallets[1] = user2;
        wallets[2] = user3;
        red.setParticipants(userIds, wallets);

        vm.deal(address(red), 10 ether);
        uint256 requestId = red.requestDraw();
        assertTrue(red.drawInProgress());
        assertEq(red.getPendingDrawSnapshot(requestId).length, 3);

        uint256[] memory randomWords = new uint256[](3);
        randomWords[0] = 0x1234567890abcdef1234567890abcdef00000000000000000000000000000001;
        randomWords[1] = 0x1234567890abcdef1234567890abcdef00000000000000000000000000000002;
        randomWords[2] = 0xaabbccdd112233441122334411223344000000000000000000000000000003;

        wrapper.fulfill(requestId, randomWords);

        assertFalse(red.drawInProgress());
        assertGt(user1.balance, 0);
        assertGt(user2.balance, 0);
        assertGt(user3.balance, 0);
        assertEq(user1.balance + user2.balance + user3.balance, 10 ether);
    }

    function test_TopPrize_AtLeastMinTopBps() public {
        uint256[] memory userIds = new uint256[](3);
        userIds[0] = 1;
        userIds[1] = 2;
        userIds[2] = 3;
        address[] memory wallets = new address[](3);
        wallets[0] = user1;
        wallets[1] = user2;
        wallets[2] = user3;
        red.setParticipants(userIds, wallets);

        vm.deal(address(red), 100 ether);
        uint256 requestId = red.requestDraw();

        uint256[] memory randomWords = new uint256[](3);
        randomWords[0] = 0xffffffffffffffffffffffffffffffff00000000000000000000000000000000;
        randomWords[1] = 0x100000000000000000000000000000000000000000000000000000000000000;
        randomWords[2] = 0x100000000000000000000000000000000000000000000000000000000000000;
        wrapper.fulfill(requestId, randomWords);

        uint256 topShare = user1.balance;
        assertGe(topShare, (100 ether * MIN_TOP_BPS) / 10000, "top prize should be at least 10%");
    }

    function test_WithdrawLeftover_OnlyOwner() public {
        vm.deal(address(red), 5 ether);
        red.withdrawLeftover(2 ether);
        assertEq(owner.balance, 2 ether);
        assertEq(address(red).balance, 3 ether);
    }

    function test_ClearParticipants_WhenNotDrawing() public {
        uint256[] memory userIds = new uint256[](1);
        userIds[0] = 1;
        address[] memory wallets = new address[](1);
        wallets[0] = user1;
        red.setParticipants(userIds, wallets);
        assertEq(red.getParticipantCount(), 1);
        red.clearParticipants();
        assertEq(red.getParticipantCount(), 0);
        assertEq(red.participants(1), address(0));
    }

    function test_RequestDraw_NoParticipants_Reverts() public {
        vm.expectRevert(RedEnvelopeVRF.NoParticipants.selector);
        red.requestDraw();
    }

    function test_SetMinTopBps() public {
        red.setMinTopBps(2000);
        assertEq(red.minTopBps(), 2000);
        vm.expectRevert(RedEnvelopeVRF.InvalidMinTopBps.selector);
        red.setMinTopBps(10001);
    }
}
