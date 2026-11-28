// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { Monitor } from "../src/Monitor.sol";
import { ReactiveGuardian } from "../src/ReactiveGuardian.sol";
import { Rescuer } from "../src/Rescuer.sol";
import { IReactive } from "../src/interfaces/IReactive.sol";
import { ISystemContract } from "../src/interfaces/ISystemContract.sol";
import { MockUSDC, MockPool } from "./mocks/MockAave.sol";
import { MockSystem, MockCallbackProxy } from "./mocks/MockSystem.sol";

/// @notice Local end-to-end tests for the Liquidation Guardian.
/// No reactive-lib / reactive-test-lib is used anywhere here: the system
/// contract and callback proxy are OUR mocks (test/mocks/), because the
/// legacy test lib targets the retired ReactVM model (0xfffFfF), not the
/// current Omni system contract (0x8888...).
contract LiquidationGuardianTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant BASE_SEPOLIA = 84532;
    // The real Tzer0 testnet wallet, used here only as an address.
    address internal constant USER = 0x2d3162d14163E779B444D3362F73Aa22561e0fa0;

    // Demo position, from live Base Sepolia oracle values (2026-11-28):
    // 0.05 WETH @ $1,659.24362662 = $82.96218133 collateral (8dp base units).
    uint256 internal constant COLLATERAL_BASE = 8_296_218_133;
    uint256 internal constant DEBT_50_USDC_BASE = 5_000_000_000; // 50 USDC
    uint256 internal constant DEBT_60_USDC_BASE = 6_000_000_000; // 60 USDC

    MockUSDC internal usdc;
    MockPool internal pool;    MockSystem internal sys;
    MockCallbackProxy internal proxy;
    Monitor internal monitor;
    ReactiveGuardian internal guardian;
    Rescuer internal rescuer;

    uint256 internal constant HEALTH_DROPPED_TOPIC =
        0xa261d77241d2b9846d8e4446ac0696f93bad1c0baaf217d03a2bd3845ffbd075;
    uint256 internal constant RESCUED_TOPIC =
        0xc9155810c8768647ec5a7798d34aa556776b5e71d66008911f4dc887afe38c8f;

    // The test contract is the owner; withdraw() also sends the Rescuer's
    // ETH balance, so this contract must accept ETH.
    receive() external payable {}

    function setUp() public {
        vm.deal(address(this), 1 ether);
        // Etch OUR mock system contract at the real SYSTEM address so the
        // Guardian's constructor subscribe() lands in the mock.
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);
        sys = MockSystem(payable(SYSTEM_ADDR));

        usdc = new MockUSDC();
        pool = new MockPool(usdc);
        proxy = new MockCallbackProxy();
        monitor = new Monitor(address(pool));
        guardian = new ReactiveGuardian{ value: 0 }(address(monitor), address(this));
        rescuer = new Rescuer{ value: 0.01 ether }(
            address(proxy), address(guardian), address(pool), address(usdc), address(this)
        );
        guardian.setRescuer(address(rescuer));

        // Rescue reserve: 10 test USDC.
        usdc.mint(address(rescuer), 10_000_000);
    }

    // ---------- helpers ----------

    function _setPosition(uint256 collateralBase, uint256 debtBase) internal {
        pool.setPosition(USER, collateralBase, debtBase);
    }

    function _hfOfUser() internal view returns (uint256) {
        (, , , , , uint256 hf) = pool.getUserAccountData(USER);
        return hf;
    }

    /// @notice Build the LogRecord the network would deliver for a
    /// HealthDropped event, from a recorded log.
    function _logRecordFrom(Vm.Log memory log) internal view returns (IReactive.LogRecord memory) {
        return IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: address(0), // set by caller
            topic0: uint256(log.topics[0]),
            topic1: uint256(log.topics[1]),
            topic2: uint256(log.topics[2]),
            topic3: 0,
            data: log.data,
            blockNumber: block.number,
            opCode: 3,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
    }

    function _triggerAlert() internal returns (IReactive.LogRecord memory) {
        vm.recordLogs();
        monitor.checkHealth(USER);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "expected exactly one HealthDropped");
        IReactive.LogRecord memory rec = _logRecordFrom(logs[0]);
        rec.contractAddress = address(monitor);
        return rec;
    }

    function _deliverCallback() internal returns (bool ok) {
        (ok, ) = _deliverCallbackWithLogs();
    }

    /// @notice Deliver the requested callback and return the logs it
    /// produced (so tests can feed the Rescued log back to the Guardian,
    /// the way the network would deliver it as a subscribed event).
    function _deliverCallbackWithLogs() internal returns (bool ok, Vm.Log[] memory logs) {
        // Public struct getter returns the members as a tuple.
        (uint256 cbChainId, address cbRecipient, uint64 cbGasLimit, bytes memory cbPayload) = sys.lastCallback();
        ISystemContract.CallbackConfiguration_V_1_0 memory cb = ISystemContract.CallbackConfiguration_V_1_0({
            chainId: cbChainId,
            recipient: cbRecipient,
            gasLimit: cbGasLimit,
            payload: cbPayload
        });
        assertEq(cb.chainId, BASE_SEPOLIA, "callback chain");
        assertEq(cb.recipient, address(rescuer), "callback recipient");
        assertEq(cb.gasLimit, 1_000_000, "callback gas limit");
        // Simulate the network overwriting the first payload arg with the
        // reactive contract's address.
        bytes memory delivered = abi.encodeWithSignature("rescue(address,address)", address(guardian), USER);
        assertEq(cb.payload, abi.encodeWithSignature("rescue(address,address)", address(0), USER), "payload shape");
        vm.recordLogs();
        (ok, ) = proxy.deliver(cb.recipient, delivered);
        logs = vm.getRecordedLogs();
    }

    /// @notice Find the Rescued log among recorded logs and build the
    /// LogRecord the network would deliver to the Guardian for it.
    function _rescuedLogRecord(Vm.Log[] memory logs) internal view returns (IReactive.LogRecord memory) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == bytes32(RESCUED_TOPIC)) {
                return IReactive.LogRecord({
                    chainId: BASE_SEPOLIA,
                    contractAddress: address(rescuer),
                    topic0: uint256(logs[i].topics[0]),
                    topic1: uint256(logs[i].topics[1]),
                    topic2: 0,
                    topic3: 0,
                    data: logs[i].data,
                    blockNumber: block.number,
                    opCode: 2, // LOG2: sig + user indexed
                    blockHash: 0,
                    txHash: 0,
                    logIndex: 0
                });
            }
        }
        revert("no Rescued log found");
    }

    // ---------- unit tests ----------

    function testTopicConstantMatchesEventSignature() public view {
        assertEq(
            guardian.HEALTH_DROPPED_TOPIC(),
            uint256(keccak256("HealthDropped(address,uint256,uint256,uint256,uint256)"))
        );
        assertEq(guardian.HEALTH_DROPPED_TOPIC(), HEALTH_DROPPED_TOPIC);
    }

    function testRescuedTopicConstantMatchesEventSignature() public view {
        assertEq(
            guardian.RESCUED_TOPIC(),
            uint256(keccak256("Rescued(address,uint256,uint256,uint256,bool)"))
        );
        assertEq(guardian.RESCUED_TOPIC(), RESCUED_TOPIC);
    }

    function testConstructorSubscribesToMonitor() public view {
        // Two subscriptions: HealthDropped from the Monitor (constructor)
        // and Rescued from the Rescuer (setRescuer in setUp).
        assertEq(sys.subscriptionCount(), 2, "two subscriptions");
        (uint256 chainId, address contract_, uint256 topic0, , , ) = sys.subscriptions(0);
        assertEq(chainId, BASE_SEPOLIA);
        assertEq(contract_, address(monitor));
        assertEq(topic0, HEALTH_DROPPED_TOPIC);
        (chainId, contract_, topic0, , , ) = sys.subscriptions(1);
        assertEq(chainId, BASE_SEPOLIA);
        assertEq(contract_, address(rescuer));
        assertEq(topic0, RESCUED_TOPIC);
    }

    function testMonitorSilentAboveThreshold() public {
        _setPosition(COLLATERAL_BASE, DEBT_50_USDC_BASE);
        // HF = 70.518 / 50 = 1.410 > 1.20
        assertGt(_hfOfUser(), 1.20 ether);
        vm.recordLogs();
        monitor.checkHealth(USER);
        assertEq(vm.getRecordedLogs().length, 0, "no event above threshold");
    }

    function testMonitorEmitsBelowThreshold() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        // HF = 70.518 / 60 = 1.175 < 1.20
        uint256 hf = _hfOfUser();
        assertLt(hf, 1.20 ether);
        IReactive.LogRecord memory rec = _triggerAlert();
        assertEq(rec.topic1, uint256(uint160(USER)), "topic1 = user");
        assertEq(rec.topic2, hf, "topic2 = hf");
    }

    function testRescueMathRestoresHfToTarget() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        uint256 hfBefore = _hfOfUser();
        assertLt(hfBefore, 1.20 ether);

        vm.prank(address(proxy));
        rescuer.rescue(address(guardian), USER);

        uint256 hfAfter = _hfOfUser();
        // Target 1.35; integer rounding allows a hair under.
        assertGe(hfAfter, 1.349 ether, "hf restored to ~1.35");
        assertLe(hfAfter, 1.351 ether, "hf not over-restored");
        // Expected repay: 60 - 70.518/1.35 = 7.764552 USDC.
        assertEq(usdc.balanceOf(address(rescuer)), 10_000_000 - 7_764_552, "repaid 7.764552 USDC");
    }

    function testRescuerPartialWhenReserveShort() public {
        // Drain the reserve down to 2 USDC (this test contract is the owner).
        rescuer.withdraw(address(this), 8_000_000);
        assertEq(usdc.balanceOf(address(rescuer)), 2_000_000);

        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        uint256 hfBefore = _hfOfUser();
        vm.prank(address(proxy));
        rescuer.rescue(address(guardian), USER);
        uint256 hfAfter = _hfOfUser();
        assertGt(hfAfter, hfBefore, "partial rescue still improves HF");
        assertLt(hfAfter, 1.35 ether, "partial rescue does not reach target");
        assertEq(usdc.balanceOf(address(rescuer)), 0, "reserve fully used");
    }

    function testRescuerRejectsDirectCall() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        vm.expectRevert("NotCallbackProxy");
        rescuer.rescue(address(guardian), USER);
    }

    function testRescuerRejectsWrongReactive() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        bytes memory payload = abi.encodeWithSignature("rescue(address,address)", address(0xBEEF), USER);
        (bool ok, ) = proxy.deliver(address(rescuer), payload);
        assertFalse(ok, "wrong reactive must fail");
    }

    // ---------- full-cycle tests ----------

    function testFullCycleMonitorToRescue() public {
        // 1. Healthy position, then push it down by borrowing 10 more USDC.
        _setPosition(COLLATERAL_BASE, DEBT_50_USDC_BASE);
        assertGt(_hfOfUser(), 1.20 ether);
        pool.borrow(address(usdc), 10_000_000, 2, 0, USER);
        assertLt(_hfOfUser(), 1.20 ether);

        // 2. Monitor emits; Guardian reacts; callback is requested.
        IReactive.LogRecord memory rec = _triggerAlert();
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        assertEq(sys.callbackCount(), 1, "one callback requested");

        // 3. Proxy delivers; Rescuer repays; HF restored.
        bool ok = _deliverCallback();
        assertTrue(ok, "callback delivery succeeded");
        uint256 hfAfter = _hfOfUser();
        assertGe(hfAfter, 1.349 ether);
        assertLe(hfAfter, 1.351 ether);
    }

    function testGuardianIgnoresDuplicateAlert() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec = _triggerAlert();
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        assertEq(sys.callbackCount(), 1);
        // Same alert again (repeated Monitor poke, same HF): no 2nd callback.
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        assertEq(sys.callbackCount(), 1, "duplicate HF must not re-trigger");
    }

    function testGuardianIgnoresAboveThresholdLog() public {
        _setPosition(COLLATERAL_BASE, DEBT_50_USDC_BASE);
        // Forge a log with HF 1.41 (above threshold).
        IReactive.LogRecord memory rec = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: address(monitor),
            topic0: HEALTH_DROPPED_TOPIC,
            topic1: uint256(uint160(USER)),
            topic2: 1.41 ether,
            topic3: 0,
            data: "",
            blockNumber: block.number,
            opCode: 3,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        assertEq(sys.callbackCount(), 0, "no callback above threshold");
    }

    function testGuardianIgnoresWrongChainAndContract() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec = _triggerAlert();
        // Wrong chain (Unichain Sepolia).
        IReactive.LogRecord memory wrongChain = rec;
        wrongChain.chainId = 1301;
        vm.prank(SYSTEM_ADDR);
        guardian.react(wrongChain);
        // Wrong contract.
        IReactive.LogRecord memory wrongContract = rec;
        wrongContract.contractAddress = address(0xBEEF);
        vm.prank(SYSTEM_ADDR);
        guardian.react(wrongContract);
        assertEq(sys.callbackCount(), 0, "no callback for wrong chain/contract");
    }

    function testReactRevertsForNonSystemCaller() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec = _triggerAlert();
        vm.expectRevert("NotAuthorized");
        guardian.react(rec);
    }

    function testSupplyAndBorrowFlowMirrorsDemo() public {
        // Demo setup path: supply 0.05 WETH, borrow 50 USDC, borrow 10 more.
        pool.supply(address(0), 0.05 ether, USER, 0);
        (uint256 coll, , , , , ) = pool.getUserAccountData(USER);
        assertEq(coll, COLLATERAL_BASE, "supply sets collateral from oracle price");
        pool.borrow(address(usdc), 50_000_000, 2, 0, USER);
        assertGt(_hfOfUser(), 1.20 ether);
        pool.borrow(address(usdc), 10_000_000, 2, 0, USER);
        assertLt(_hfOfUser(), 1.20 ether);
    }

    // ---------- payment tests (Blocker 1) ----------

    function testGuardianPayRevertsForNonSystem() public {
        vm.deal(address(guardian), 1 ether);
        vm.expectRevert("NotSystem");
        guardian.pay(0.1 ether);
    }

    function testGuardianPaySettlesCharge() public {
        vm.deal(address(guardian), 1 ether);
        // Charge with empty reserves: the system calls pay() on the
        // Guardian, which hands over balance. Debt must end at zero —
        // a balance sitting in the contract settles nothing on its own,
        // pay() is what moves it.
        // (Balance asserted as a delta: on a fork the etched system
        // address may already hold ETH from the forked chain state.)
        uint256 sysBalBefore = address(sys).balance;
        sys.charge(address(guardian), 0.3 ether);
        assertEq(sys.debt(address(guardian)), 0, "debt settled via pay()");
        assertEq(address(guardian).balance, 0.7 ether, "guardian paid 0.3");
        assertEq(address(sys).balance - sysBalBefore, 0.3 ether, "system received 0.3");
    }

    function testGuardianCoverDebtAfterStrandedCharge() public {
        // Guardian has no balance: the charge's pay() reverts, debt stands.
        sys.charge(address(guardian), 0.3 ether);
        assertEq(sys.debt(address(guardian)), 0.3 ether, "debt stands when pay fails");
        // Direct-fund fallback: transfer, then coverDebt() settles it.
        vm.deal(address(guardian), 1 ether);
        uint256 sysBalBefore = address(sys).balance;
        guardian.coverDebt();
        assertEq(sys.debt(address(guardian)), 0, "coverDebt settled the debt");
        assertEq(address(sys).balance - sysBalBefore, 0.3 ether, "system received 0.3");
        assertEq(address(guardian).balance, 0.7 ether, "guardian kept the rest");
    }

    function testGuardianDepositToSettlesDebtFirst() public {
        sys.charge(address(guardian), 0.3 ether);
        assertEq(sys.debt(address(guardian)), 0.3 ether, "debt stands");
        // Primary funding route: depositTo settles debt, remainder is reserves.
        sys.depositTo{ value: 0.5 ether }(address(guardian));
        assertEq(sys.debt(address(guardian)), 0, "depositTo cleared debt");
        assertEq(sys.reserves(address(guardian)), 0.2 ether, "remainder became reserves");
        // A later charge consumes reserves before any new debt accrues.
        sys.charge(address(guardian), 0.1 ether);
        assertEq(sys.reserves(address(guardian)), 0.1 ether, "charge spent reserves");
        assertEq(sys.debt(address(guardian)), 0, "no debt while reserves last");
    }

    function testGuardianCoverDebtOnlyOwner() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert("NotOwner");
        guardian.coverDebt();
    }

    function testRescuerPayRevertsForNonProxy() public {
        vm.expectRevert("NotCallbackProxy");
        rescuer.pay(0.1 ether);
    }

    function testRescuerPayAndCoverDebt() public {
        // Rescuer holds 0.01 ETH from construction.
        proxy.charge(address(rescuer), 0.005 ether);
        assertEq(proxy.debt(address(rescuer)), 0, "small charge settled via pay()");
        assertEq(address(proxy).balance, 0.005 ether, "proxy received 0.005");
        // A charge bigger than the balance: pay() reverts, debt stands.
        proxy.charge(address(rescuer), 0.05 ether);
        assertEq(proxy.debt(address(rescuer)), 0.05 ether, "debt stands when pay fails");
        // Direct-fund fallback: transfer, then coverDebt() settles it.
        vm.deal(address(rescuer), 1 ether);
        rescuer.coverDebt();
        assertEq(proxy.debt(address(rescuer)), 0, "coverDebt settled the debt");
        assertEq(address(proxy).balance, 0.055 ether, "proxy received 0.005 + 0.05");
    }

    function testRescuerDepositToSettlesDebtFirst() public {
        proxy.charge(address(rescuer), 0.05 ether);
        assertEq(proxy.debt(address(rescuer)), 0.05 ether, "debt stands");
        proxy.depositTo{ value: 0.08 ether }(address(rescuer));
        assertEq(proxy.debt(address(rescuer)), 0, "depositTo cleared debt");
        assertEq(proxy.reserves(address(rescuer)), 0.03 ether, "remainder became reserves");
    }

    function testChargingAfterCallbackSettles() public {
        // Full cycle first, then the proxy charges for the callback.
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec = _triggerAlert();
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        bool ok = _deliverCallback();
        assertTrue(ok, "callback delivery succeeded");
        assertGe(_hfOfUser(), 1.349 ether, "HF restored");
        // Callback fee: reserves are empty, so the proxy calls pay().
        proxy.charge(address(rescuer), 0.005 ether);
        assertEq(proxy.debt(address(rescuer)), 0, "callback charge settled via pay()");
    }

    // ---------- dedup-clearing test (should-fix 3) ----------

    function testDedupClearedByRescuedEvent() public {
        _setPosition(COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec = _triggerAlert();
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec);
        assertEq(sys.callbackCount(), 1, "first callback requested");
        assertEq(guardian.lastAlertHf(USER), _hfOfUser(), "dedup state set");

        // Deliver the callback; feed the Rescued log back to the Guardian
        // the way the network would (it is subscribed to the Rescuer).
        (bool ok, Vm.Log[] memory logs) = _deliverCallbackWithLogs();
        assertTrue(ok, "callback delivery succeeded");
        IReactive.LogRecord memory rescued = _rescuedLogRecord(logs);
        vm.prank(SYSTEM_ADDR);
        guardian.react(rescued);
        assertEq(guardian.lastAlertHf(USER), 0, "Rescued cleared the dedup state");

        // Same HF drop again (demo re-run): must trigger a second callback.
        pool.setPosition(USER, COLLATERAL_BASE, DEBT_60_USDC_BASE);
        IReactive.LogRecord memory rec2 = _triggerAlert();
        vm.prank(SYSTEM_ADDR);
        guardian.react(rec2);
        assertEq(sys.callbackCount(), 2, "re-run triggers a second callback");
    }

    // ---------- zero-address validation (should-fix 6) ----------

    function testZeroAddressValidation() public {
        vm.expectRevert("ZeroPool");
        new Monitor(address(0));
        vm.expectRevert("ZeroMonitor");
        new ReactiveGuardian(address(0), address(this));
        vm.expectRevert("ZeroOwner");
        new ReactiveGuardian(address(monitor), address(0));
        vm.expectRevert("ZeroCallbackProxy");
        new Rescuer(address(0), address(guardian), address(pool), address(usdc), address(this));
        vm.expectRevert("ZeroReactive");
        new Rescuer(address(proxy), address(0), address(pool), address(usdc), address(this));
        vm.expectRevert("ZeroPool");
        new Rescuer(address(proxy), address(guardian), address(0), address(usdc), address(this));
        vm.expectRevert("ZeroUsdc");
        new Rescuer(address(proxy), address(guardian), address(pool), address(0), address(this));
        vm.expectRevert("ZeroOwner");
        new Rescuer(address(proxy), address(guardian), address(pool), address(usdc), address(0));
        vm.expectRevert("ZeroRescuer");
        guardian.setRescuer(address(0));
    }
}
