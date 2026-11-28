// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPoolMinimal, IERC20Minimal } from "./interfaces/IPoolMinimal.sol";
import { ICallbackProxy } from "./interfaces/ICallbackProxy.sol";

/// @title Rescuer — callback receiver on Base Sepolia
/// @notice Receives the Reactive callback and repays enough of the user's
/// USDC debt to restore their Aave health factor to TARGET_HF (1.35).
/// The repay amount is computed on-chain from live Aave data, so it stays
/// correct if the oracle price moves between the alert and the callback.
/// @dev Mirrors the public Reactive Omni callback pattern
/// (dev.reactive.network, "Callback Contracts"): the callback proxy is
/// msg.sender (onlyServiceProvider) and the first payload argument is the
/// reactive contract's address, injected by the network (onlyCallbackSender).
/// Both checks are required — one without the other is forgeable.
/// The proxy bills this contract for callback execution in Base Sepolia ETH,
/// so it must hold ETH as well as the USDC rescue reserve. Funding: the
/// PRIMARY route is the proxy's depositTo(address(this)) (credits reserves,
/// settles debt first); the fallback is a direct ETH transfer + coverDebt().
/// A balance sitting here settles nothing on its own — pay() + coverDebt()
/// (AbstractPayer semantics, dev.reactive.network/economy) exist for that.
/// Both are minimal so the charge fits the 50,000-gas payment budget.
/// USDC reserve is funded by plain transfer.
/// Only ONE position, ONE threshold, ONE rescue action — by design.
contract Rescuer {
    IPoolMinimal public immutable POOL;
    IERC20Minimal public immutable USDC;

    /// @notice Callback proxy on Base Sepolia. CURRENT Omni proxy
    /// 0x476F44b11F5C942c58f4c8E3d0300E5710743585 (218 bytes; fee getters
    /// _gasPriceCoeffPer1000=1100, _extraGas=80000, _maxChargeGas=50000).
    /// The legacy proxy 0xa6eA49Ed671B8a4dfCDd34E36b7a75Ac79B8A5a6 (6,312
    /// bytes) has fee getters that revert — do NOT use it.
    address public immutable CALLBACK_PROXY;
    /// @notice The ReactiveGuardian on Lasna authorised to trigger rescues.
    address public immutable REACTIVE;

    address public owner;

    /// @notice Aave base currency is USD with 8 decimals. USDC has 6.
    /// repayToken = repayBase * 10**6 / 10**8. Verified against the live
    /// price oracle (WETH price 165924362662 == $1,659.24 at 8dp).
    uint256 public constant BASE_DECIMALS = 8;
    uint256 public immutable USDC_DECIMALS;

    /// @notice Rescue only fires while HF is below this. 1.20e18 == HF 1.20.
    uint256 public constant THRESHOLD = 1.20 ether;
    /// @notice Health factor the rescue restores to. 1.35e18 == HF 1.35.
    uint256 public constant TARGET_HF = 1.35 ether;

    /// @notice Aave variable-rate borrow mode.
    uint256 public constant VARIABLE_RATE = 2;

    event Rescued(
        address indexed user,
        uint256 healthFactorBefore,
        uint256 healthFactorAfter,
        uint256 repaidUsdc,
        bool wasPartial
    );
    event ReserveFunded(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 usdcAmount, uint256 ethAmount);
    event DebtCovered(uint256 amount);

    modifier onlyOwner() {
        require(msg.sender == owner, "NotOwner");
        _;
    }

    /// @notice Payable so the contract can be funded with ETH (callback gas)
    /// at deployment. The USDC reserve is funded separately by transfer.
    constructor(address callbackProxy_, address reactive_, address pool_, address usdc_, address owner_)
        payable
    {
        require(callbackProxy_ != address(0), "ZeroCallbackProxy");
        require(reactive_ != address(0), "ZeroReactive");
        require(pool_ != address(0), "ZeroPool");
        require(usdc_ != address(0), "ZeroUsdc");
        require(owner_ != address(0), "ZeroOwner");
        CALLBACK_PROXY = callbackProxy_;
        REACTIVE = reactive_;
        POOL = IPoolMinimal(pool_);
        USDC = IERC20Minimal(usdc_);
        USDC_DECIMALS = USDC.decimals();
        owner = owner_;
    }

    receive() external payable {}

    /// @notice Pay the callback proxy from this contract's balance.
    /// Called BY the proxy when a callback fee is charged and reserves
    /// are empty. Minimal on purpose: a plain transfer, inside the
    /// 50,000-gas payment budget. Anyone else calling it reverts.
    function pay(uint256 amount_) external {
        require(msg.sender == CALLBACK_PROXY, "NotCallbackProxy");
        _pay(payable(msg.sender), amount_);
    }

    /// @notice Settle outstanding debt with the callback proxy from this
    /// contract's balance. Manual wrapper for the direct-funding fallback:
    /// transfer ETH to this contract, then call coverDebt(). The PRIMARY
    /// funding route is CALLBACK_PROXY.depositTo(address(this)), which
    /// settles debt without this contract's cooperation.
    function coverDebt() external onlyOwner {
        uint256 amount = ICallbackProxy(CALLBACK_PROXY).debt(address(this));
        _pay(payable(CALLBACK_PROXY), amount);
        emit DebtCovered(amount);
    }

    function _pay(address payable recipient_, uint256 amount_) internal {
        require(address(this).balance >= amount_, "Insufficient funds");
        if (amount_ > 0) {
            (bool success,) = recipient_.call{ value: amount_ }("");
            require(success, "Transfer failed");
        }
    }

    /// @notice Callback entry point. First arg is the reactive contract
    /// address, injected by the network over the address(0) placeholder.
    function rescue(address reactive_, address user_) external {
        require(msg.sender == CALLBACK_PROXY, "NotCallbackProxy");
        require(reactive_ == REACTIVE, "NotAuthorizedReactive");

        (
            uint256 collateralBase,
            uint256 debtBase,
            ,
            uint256 liqThreshold,
            ,
            uint256 hfBefore
        ) = POOL.getUserAccountData(user_);
        require(hfBefore < THRESHOLD, "HealthFactorNotLow");

        // Debt that would leave HF exactly at TARGET_HF:
        // targetDebt = collateral * liqThreshold / TARGET_HF
        // (collateralBase in 8dp USD, liqThreshold in bps, HF 1e18-scaled).
        uint256 targetDebtBase = (collateralBase * liqThreshold * 1e18) / (10_000 * TARGET_HF);
        require(debtBase > targetDebtBase, "NoRepayNeeded");
        uint256 repayBase = debtBase - targetDebtBase;
        uint256 repayToken = (repayBase * (10 ** USDC_DECIMALS)) / (10 ** BASE_DECIMALS);

        // If the reserve is short, repay everything held (partial rescue —
        // still improves HF; the event says so). Never revert for a short
        // reserve: a failed callback still bills gas (docs: CallbackFailure).
        uint256 reserve = USDC.balanceOf(address(this));
        bool wasPartial = false;
        if (repayToken > reserve) {
            repayToken = reserve;
            wasPartial = true;
        }
        require(repayToken > 0, "ReserveEmpty");

        USDC.approve(address(POOL), repayToken);
        uint256 repaid = POOL.repay(address(USDC), repayToken, VARIABLE_RATE, user_);

        (, , , , , uint256 hfAfter) = POOL.getUserAccountData(user_);
        emit Rescued(user_, hfBefore, hfAfter, repaid, wasPartial);
    }

    /// @notice Owner recovery for leftover reserve after the demo.
    /// The event is emitted BEFORE the external calls (checks-effects-
    /// interactions); the amounts are already known, so behaviour is
    /// unchanged.
    function withdraw(address to, uint256 usdcAmount) external onlyOwner {
        uint256 ethBal = address(this).balance;
        emit Withdrawn(to, usdcAmount, ethBal);
        if (usdcAmount > 0) {
            require(USDC.transfer(to, usdcAmount), "UsdcTransferFailed");
        }
        if (ethBal > 0) {
            (bool ok, ) = to.call{ value: ethBal }("");
            require(ok, "EthTransferFailed");
        }
    }
}
