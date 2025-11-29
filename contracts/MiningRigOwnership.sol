// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title MiningRigOwnership
 * @notice Fractional ownership of mining rigs using ERC-1155 shares.
 * @dev Uses OpenZeppelin ERC1155 + ReentrancyGuard + Ownable. Rewards are tracked per-rig
 *      using a scaled accumulator (accRewardPerShare) to avoid looping over holders.
 *      The contract supports: registering rigs, buying shares (paid or free),
 *      per-wallet cap, safe transfers while preserving reward accounting, deposit of ETH rewards,
 *      claiming rewards, and owner withdrawal of sale proceeds.
 */

import "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Context.sol";

contract MiningRigOwnership is ERC1155, Ownable, ReentrancyGuard {
    uint256 private constant SCALE = 1e18; // scale to preserve precision in division

    /// @notice A rig's metadata and accounting state
    struct Rig {
        uint256 totalShares;        // total number of shares created for this rig
        uint256 soldShares;         // number of shares sold so far
        uint256 pricePerShare;      // price per share in wei (0 means free)
        uint256 capPerWallet;       // maximum shares allowed per wallet (0 = no cap)
        uint256 accRewardPerShare;  // scaled accumulated reward per sold share
        bool exists;                // whether rig exists
    }

    // incremental rig id (starts from 1)
    uint256 public nextRigId = 1;

    // rigId => Rig
    mapping(uint256 => Rig) public rigs;

    // reward accounting:
    // credits[rigId][user] stores accumulated rewards (in wei) that user can claim
    mapping(uint256 => mapping(address => uint256)) public credits;

    // rewardDebt[rigId][user] stores the user's snapshot of (balance * accRewardPerShare)
    mapping(uint256 => mapping(address => uint256)) public rewardDebt;

    // proceeds from paid share sales (owner withdrawable)
    uint256 public saleProceeds;

    // Events
    event RigRegistered(uint256 indexed rigId, uint256 totalShares, uint256 pricePerShare, uint256 capPerWallet);
    event RigUpdated(uint256 indexed rigId, uint256 pricePerShare, uint256 capPerWallet);
    event SharesBought(address indexed buyer, uint256 indexed rigId, uint256 quantity, uint256 paid);
    event RewardsDeposited(uint256 indexed rigId, uint256 amount, uint256 accRewardPerShare);
    event RewardsClaimed(address indexed user, uint256 indexed rigId, uint256 amount);
    event ProceedsWithdrawn(address indexed to, uint256 amount);

    /**
     * @param uri_ base metadata URI for ERC1155
     */
    constructor(string memory uri_) ERC1155(uri_) {}

    // -----------------------------
    // Rig management
    // -----------------------------

    /**
     * @notice Register a new mining rig (creates a new tokenId)
     * @param totalShares total number of fractional shares for this rig
     * @param pricePerShareWei price per share in wei (0 for free shares)
     * @param capPerWallet maximum shares a single wallet can hold for this rig (0 = no cap)
     * @return rigId newly created rig id
     */
    function registerRig(
        uint256 totalShares,
        uint256 pricePerShareWei,
        uint256 capPerWallet
    ) external onlyOwner returns (uint256 rigId) {
        require(totalShares > 0, "MiningRig: totalShares must be > 0");

        rigId = nextRigId++;
        rigs[rigId] = Rig({
            totalShares: totalShares,
            soldShares: 0,
            pricePerShare: pricePerShareWei,
            capPerWallet: capPerWallet,
            accRewardPerShare: 0,
            exists: true
        });

        emit RigRegistered(rigId, totalShares, pricePerShareWei, capPerWallet);
    }

    /**
     * @notice Owner can update price or cap for an existing rig
     */
    function updateRigSettings(uint256 rigId, uint256 newPricePerShareWei, uint256 newCapPerWallet) external onlyOwner {
        Rig storage rig = rigs[rigId];
        require(rig.exists, "MiningRig: rig not found");
        rig.pricePerShare = newPricePerShareWei;
        rig.capPerWallet = newCapPerWallet;
        emit RigUpdated(rigId, newPricePerShareWei, newCapPerWallet);
    }

    // -----------------------------
    // Buying shares
    // -----------------------------

    /**
     * @notice Buy `quantity` shares of rig `rigId`. Paid in ETH according to pricePerShare.
     * @dev Prevents oversell and enforces per-wallet cap if set.
     */
    function buyShares(uint256 rigId, uint256 quantity) external payable nonReentrant {
        Rig storage rig = rigs[rigId];
        require(rig.exists, "MiningRig: rig !exists");
        require(quantity > 0, "MiningRig: quantity must be > 0");
        require(rig.soldShares + quantity <= rig.totalShares, "MiningRig: oversell");

        if (rig.capPerWallet > 0) {
            require(balanceOf(msg.sender, rigId) + quantity <= rig.capPerWallet, "MiningRig: cap exceeded");
        }

        uint256 cost = rig.pricePerShare * quantity;
        require(msg.value == cost, "MiningRig: incorrect ETH sent");

        // Before minting, settle reward accounting for buyer (to avoid losing past credits)
        _accrue(msg.sender, rigId);

        rig.soldShares += quantity;
        _mint(msg.sender, rigId, quantity, "");

        if (cost > 0) {
            saleProceeds += cost;
        }

        emit SharesBought(msg.sender, rigId, quantity, cost);
    }

    // -----------------------------
    // Reward deposit & claim
    // -----------------------------

    /**
     * @notice Owner deposits rewards (ETH) for a specific rig. Rewards are distributed among sold shares only.
     * @dev accRewardPerShare increases by (amount * SCALE) / soldShares to maintain precision.
     */
    function depositRewards(uint256 rigId) external payable onlyOwner {
        Rig storage rig = rigs[rigId];
        require(rig.exists, "MiningRig: rig !exists");
        require(msg.value > 0, "MiningRig: no ETH");
        require(rig.soldShares > 0, "MiningRig: no holders");

        // Increase accumulated reward per sold share
        rig.accRewardPerShare += (msg.value * SCALE) / rig.soldShares;

        emit RewardsDeposited(rigId, msg.value, rig.accRewardPerShare);
    }

    /**
     * @notice View pending rewards for a user on a rig
     */
    function pendingRewards(uint256 rigId, address account) public view returns (uint256) {
        Rig storage rig = rigs[rigId];
        if (!rig.exists) return 0;
        uint256 bal = balanceOf(account, rigId);
        uint256 accumulated = (bal * rig.accRewardPerShare) / SCALE;
        if (accumulated < rewardDebt[rigId][account]) return credits[rigId][account];
        return credits[rigId][account] + (accumulated - rewardDebt[rigId][account]);
    }

    /**
     * @notice Claim accumulated rewards for a specific rig
     */
    function claimRewards(uint256 rigId) external nonReentrant {
        Rig storage rig = rigs[rigId];
        require(rig.exists, "MiningRig: rig !exists");

        // bring user's accounting up-to-date
        _accrue(msg.sender, rigId);

        uint256 amount = credits[rigId][msg.sender];
        require(amount > 0, "MiningRig: nothing to claim");

        credits[rigId][msg.sender] = 0;

        // transfer ETH to user (checks-effects-interactions done)
        (bool ok, ) = msg.sender.call{value: amount}("");
        require(ok, "MiningRig: ETH transfer failed");

        emit RewardsClaimed(msg.sender, rigId, amount);
    }

    // -----------------------------
    // Owner: withdraw sale proceeds
    // -----------------------------

    function withdrawProceeds(address payable to, uint256 amount) external onlyOwner nonReentrant {
        require(amount > 0 && amount <= saleProceeds, "MiningRig: bad amount");
        saleProceeds -= amount;
        (bool ok, ) = to.call{value: amount}("");
        require(ok, "MiningRig: withdraw failed");
        emit ProceedsWithdrawn(to, amount);
    }

    // -----------------------------
    // Internal reward accounting helpers
    // -----------------------------

    /**
     * @dev Update a user's credits and rewardDebt according to the current accRewardPerShare.
     *      This function is called on mint, transfer, and claim to keep accounting consistent.
     */
    function _accrue(address account, uint256 rigId) internal {
        Rig storage rig = rigs[rigId];
        if (!rig.exists) return;

        uint256 bal = balanceOf(account, rigId);
        uint256 accumulated = (bal * rig.accRewardPerShare) / SCALE;
        uint256 owed = 0;
        if (accumulated > rewardDebt[rigId][account]) {
            owed = accumulated - rewardDebt[rigId][account];
            credits[rigId][account] += owed;
        }
        rewardDebt[rigId][account] = (bal * rig.accRewardPerShare) / SCALE;
    }

    /**
     * @dev Override _beforeTokenTransfer to maintain correct reward accounting when balances change
     *      This handles mint (from == 0), burn (to == 0), and transfers.
     */
    function _beforeTokenTransfer(
        address operator,
        address from,
        address to,
        uint256[] memory ids,
        uint256[] memory amounts,
        bytes memory data
    ) internal override {
        super._beforeTokenTransfer(operator, from, to, ids, amounts, data);

        for (uint256 i = 0; i < ids.length; i++) {
            uint256 id = ids[i];
            Rig storage rig = rigs[id];
            if (!rig.exists) continue;

            uint256 acc = rig.accRewardPerShare;

            // update sender accounting
            if (from != address(0)) {
                uint256 fromBal = balanceOf(from, id);
                uint256 accumulatedFrom = (fromBal * acc) / SCALE;
                if (accumulatedFrom > rewardDebt[id][from]) {
                    credits[id][from] += (accumulatedFrom - rewardDebt[id][from]);
                }
                uint256 newFromBal = fromBal - amounts[i];
                rewardDebt[id][from] = (newFromBal * acc) / SCALE;
            }

            // update recipient accounting
            if (to != address(0)) {
                uint256 toBal = balanceOf(to, id);
                uint256 accumulatedTo = (toBal * acc) / SCALE;
                if (accumulatedTo > rewardDebt[id][to]) {
                    credits[id][to] += (accumulatedTo - rewardDebt[id][to]);
                }
                uint256 newToBal = toBal + amounts[i];
                rewardDebt[id][to] = (newToBal * acc) / SCALE;
            }
        }
    }

    // -----------------------------
    // URI management & fallbacks
    // -----------------------------

    function setURI(string memory newuri) external onlyOwner {
        _setURI(newuri);
    }

    receive() external payable {}
    fallback() external payable {}
}
