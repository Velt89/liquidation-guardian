// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { Monitor } from "../src/Monitor.sol";

/// @notice Read-only fork tests against REAL Aave V3 on Base Sepolia.
/// Run with: forge test --fork-url https://sepolia.base.org --match-contract ForkAaveTest
/// These make NO state changes and sign NOTHING. They pin the addresses in
/// DESIGN.md to live chain data; if Aave redeploys, these fail first.
contract ForkAaveTest is Test {
    address internal constant POOL = 0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27;
    address internal constant PROVIDER = 0xE4C23309117Aa30342BFaae6c95c6478e0A4Ad00;
    address internal constant DATA_PROVIDER = 0xBc9f5b7E248451CdD7cA54e717a2BFe1F32b566b;
    address internal constant PRICE_ORACLE = 0x943b0dE18d4abf4eF02A85912F8fc07684C141dF;
    address internal constant WETH = 0x4200000000000000000000000000000000000006;
    address internal constant USDC = 0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f;
    address internal constant A_WETH = 0x73a5bB60b0B0fc35710DDc0ea9c407031E31Bdbb;
    address internal constant A_USDC = 0x10F1A9D11CDf50041f3f8cB7191CBE2f31750ACC;
    /// @notice CURRENT Omni callback proxy on Base Sepolia (verified
    /// 2026-11-28: 218 bytes; fee getters 1100 / 80000 / 50000). The legacy
    /// proxy 0xa6eA49Ed671B8a4dfCDd34E36b7a75Ac79B8A5a6 (6,312 bytes) has
    /// fee getters that revert — do NOT use it.
    address internal constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    /// @notice Current Omni callback proxy on Unichain Sepolia (same fee
    /// model, verified 2026-11-28).
    address internal constant UNICHAIN_PROXY = 0x775c9B990ADe401060B78D0e98684eEf8d2466C1;
    address internal constant USER = 0x2d3162d14163E779B444D3362F73Aa22561e0fa0; // Tzer0 wallet

    function testFork_ProviderPointsToPool() public view {
        (bool ok, bytes memory ret) = PROVIDER.staticcall(abi.encodeWithSignature("getPool()"));
        require(ok, "getPool call failed");
        assertEq(abi.decode(ret, (address)), POOL, "provider.getPool() must be the Pool");
    }

    function testFork_ProviderPointsToDataProvider() public view {
        (bool ok, bytes memory ret) = PROVIDER.staticcall(abi.encodeWithSignature("getPoolDataProvider()"));
        require(ok, "getPoolDataProvider call failed");
        assertEq(abi.decode(ret, (address)), DATA_PROVIDER, "provider must point at 0xBc9f, NOT 0x3cB7");
    }

    function testFork_DataProviderTokenMap() public view {
        (bool ok, bytes memory ret) =
            DATA_PROVIDER.staticcall(abi.encodeWithSignature("getReserveTokensAddresses(address)", WETH));
        require(ok, "WETH token map failed");
        (address aToken, , ) = abi.decode(ret, (address, address, address));
        assertEq(aToken, A_WETH, "WETH aToken");

        (ok, ret) = DATA_PROVIDER.staticcall(abi.encodeWithSignature("getReserveTokensAddresses(address)", USDC));
        require(ok, "USDC token map failed");
        (aToken, , ) = abi.decode(ret, (address, address, address));
        assertEq(aToken, A_USDC, "USDC aToken");
    }

    function testFork_OraclePricesSane() public view {
        (bool ok, bytes memory ret) =
            PRICE_ORACLE.staticcall(abi.encodeWithSignature("getAssetPrice(address)", WETH));
        require(ok, "WETH price failed");
        uint256 wethPrice = abi.decode(ret, (uint256));
        // 8dp USD: $1,659.24 at check time; sane range $100-$10,000.
        assertGt(wethPrice, 100 * 1e8);
        assertLt(wethPrice, 10_000 * 1e8);

        (ok, ret) = PRICE_ORACLE.staticcall(abi.encodeWithSignature("getAssetPrice(address)", USDC));
        require(ok, "USDC price failed");
        uint256 usdcPrice = abi.decode(ret, (uint256));
        assertGt(usdcPrice, 0.99 ether / 1e10); // ~$0.99 (8dp)
        assertLt(usdcPrice, 1.01 ether / 1e10); // ~$1.01 (8dp)
    }

    function testFork_WethReserveConfig() public view {
        (bool ok, bytes memory ret) = DATA_PROVIDER.staticcall(
            abi.encodeWithSignature("getReserveConfigurationData(address)", WETH)
        );
        require(ok, "WETH config failed");
        (
            uint256 decimals,
            uint256 ltv,
            uint256 liqThreshold,
            ,
            ,
            bool collateralEnabled,
            ,
            ,
            bool isActive,
            bool isFrozen
        ) = abi.decode(ret, (uint256, uint256, uint256, uint256, uint256, bool, bool, bool, bool, bool));
        assertEq(decimals, 18);
        assertEq(ltv, 8350);
        assertEq(liqThreshold, 8500);
        assertTrue(collateralEnabled);
        assertTrue(isActive);
        assertFalse(isFrozen);
    }

    function testFork_UserAccountDataEmpty() public view {
        (bool ok, bytes memory ret) =
            POOL.staticcall(abi.encodeWithSignature("getUserAccountData(address)", USER));
        require(ok, "getUserAccountData failed");
        (, uint256 debt, , , , uint256 hf) =
            abi.decode(ret, (uint256, uint256, uint256, uint256, uint256, uint256));
        assertEq(debt, 0, "Tzer0 wallet has no Aave debt yet");
        assertEq(hf, type(uint256).max, "no debt -> HF is max uint");
    }

    function testFork_CallbackProxyFeeModel() public view {
        // Current Omni proxy: 218 bytes of code (the legacy proxy was
        // 6,312 bytes with reverting fee getters).
        assertEq(CALLBACK_PROXY.code.length, 218, "current proxy codesize is 218 bytes");
        (bool ok, bytes memory ret) =
            CALLBACK_PROXY.staticcall(abi.encodeWithSignature("_gasPriceCoeffPer1000()"));
        require(ok, "_gasPriceCoeffPer1000 must not revert on the current proxy");
        assertEq(abi.decode(ret, (uint256)), 1100, "gas price coeff 1100");
        (ok, ret) = CALLBACK_PROXY.staticcall(abi.encodeWithSignature("_extraGas()"));
        require(ok, "_extraGas must not revert on the current proxy");
        assertEq(abi.decode(ret, (uint256)), 80_000, "extra gas 80000");
        (ok, ret) = CALLBACK_PROXY.staticcall(abi.encodeWithSignature("_maxChargeGas()"));
        require(ok, "_maxChargeGas must not revert on the current proxy");
        assertEq(abi.decode(ret, (uint256)), 50_000, "max charge gas 50000");
        // Fee accounting exists on the proxy side too.
        (ok, ret) = CALLBACK_PROXY.staticcall(abi.encodeWithSignature("debt(address)", USER));
        require(ok, "proxy debt() must exist");
        assertEq(abi.decode(ret, (uint256)), 0, "no proxy debt yet");
        (ok, ret) = CALLBACK_PROXY.staticcall(abi.encodeWithSignature("reserves(address)", USER));
        require(ok, "proxy reserves() must exist");
        assertEq(abi.decode(ret, (uint256)), 0, "no proxy reserves yet");
    }

    /// @notice Unichain-only test: forge cannot switch a Base fork to an
    /// OP-stack fork mid-run (createSelectFork refuses the EVM flavour
    /// change), so this test skips unless the run itself is forked to
    /// Unichain Sepolia. Run it with:
    /// forge test --fork-url https://sepolia.unichain.org --match-test testFork_UnichainProxyFeeModel
    /// The same values were also verified via cast on 2026-11-28.
    function testFork_UnichainProxyFeeModel() public {
        if (block.chainid != 1301) {
            vm.skip(true);
        }
        assertEq(UNICHAIN_PROXY.code.length, 218, "Unichain proxy codesize is 218 bytes");
        (bool ok, bytes memory ret) =
            UNICHAIN_PROXY.staticcall(abi.encodeWithSignature("_gasPriceCoeffPer1000()"));
        require(ok, "Unichain _gasPriceCoeffPer1000 must not revert");
        assertEq(abi.decode(ret, (uint256)), 1100, "gas price coeff 1100");
        (ok, ret) = UNICHAIN_PROXY.staticcall(abi.encodeWithSignature("_extraGas()"));
        require(ok, "Unichain _extraGas must not revert");
        assertEq(abi.decode(ret, (uint256)), 80_000, "extra gas 80000");
        (ok, ret) = UNICHAIN_PROXY.staticcall(abi.encodeWithSignature("_maxChargeGas()"));
        require(ok, "Unichain _maxChargeGas must not revert");
        assertEq(abi.decode(ret, (uint256)), 50_000, "max charge gas 50000");
    }

    function testFork_MonitorReadsLive() public {
        Monitor monitor = new Monitor(POOL);
        assertEq(monitor.healthFactorOf(USER), type(uint256).max);
        vm.recordLogs();
        monitor.checkHealth(USER);
        assertEq(vm.getRecordedLogs().length, 0, "no alert for a healthy (empty) position");
    }
}
