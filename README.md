# MiningRigOwnership

Complete project for the fractional ownership assignment (Solidity + Hardhat + Tests + Minimal Frontend).

## What is implemented
- ERC-1155 shares per rig (tokenId = rigId)
- Owner can register rigs (total shares, price per share, cap per wallet)
- Users buy shares (paid in ETH)
- Prevents oversell & enforces per-wallet cap
- Owner deposits ETH rewards per rig; rewards distributed only among sold shares
- Users claim their share of rewards
- Reward accounting remains correct across transfers
- Security: OpenZeppelin, nonReentrant on ETH flows
- Bonus: cap per wallet, transfers supported, minimal frontend demo included

## Quick start (local)
1. `git clone <repo>`
2. `npm install`
3. `npx hardhat compile`
4. `npx hardhat test` -> save screenshots of passing tests (for submission)

## Deploy to Arbitrum Sepolia (testnet)
1. Fund a deployer wallet with Sepolia test ETH for L2. Use an RPC (Alchemy/Infura) for Arbitrum Sepolia.
2. Create `.env` with `PRIVATE_KEY` and `ARBITRUM_SEPOLIA_RPC` and optional `ARBISCAN_API_KEY`.
3. `npx hardhat run scripts/deploy.ts --network arbitrumSepolia`
4. Copy the deployed address into `frontend/src/App.tsx` and run `npm start` inside `frontend` to test the UI.

## Tests & Logs
- `test/miningRig.test.ts` covers main flows: buy, oversell/cap, deposit, claim, transfer accounting.
- Include `assets/` folder with screenshots of `npx hardhat test` output and deploy logs for submission.

## Security notes
- Uses checks-effects-interactions in ETH transfers.
- Uses `nonReentrant` on buy/claim/withdraw functions.
- Precision handled with scaling constant `SCALE = 1e18` to avoid rounding errors.

## Design choices (short)
- Rewards distributed only to *sold* shares. Unsold shares do not get rewards.
- accRewardPerShare model avoids looping over holders.
- Hooks in `_beforeTokenTransfer` update credits & rewardDebt so transfers remain fair.
