import { ethers } from "hardhat";

async function main() {
  const uri = "https://example.com/metadata/{id}.json";

  const Factory = await ethers.getContractFactory("MiningRigOwnership");
  const contract = await Factory.deploy(uri);
  await contract.deployed();

  console.log("Contract deployed to:", contract.address);

  // Example registration: 100 shares, price 0.01 ETH, cap 10 per wallet
  const tx = await contract.registerRig(100, ethers.parseEther("0.01"), 10);
  const receipt = await tx.wait();
  console.log("Registered rig txHash:", receipt.transactionHash);
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
