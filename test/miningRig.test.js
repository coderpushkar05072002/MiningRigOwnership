import { expect } from "chai";
import { ethers } from "hardhat";

describe("MiningRigOwnership - core flows", function () {
  it("sells shares, prevents oversell & distributes rewards fairly", async function () {
    const [owner, alice, bob] = await ethers.getSigners();

    const Factory = await ethers.getContractFactory("MiningRigOwnership");
    const c = await Factory.deploy("ipfs://base/{id}.json");
    await c.waitForDeployment();

    // register: 100 shares, price 0, no cap
    await (await c.registerRig(100, 0, 0)).wait();

    // alice buys 30, bob buys 20
    await (await c.connect(alice).buyShares(1, 30, { value: 0 })).wait();
    await (await c.connect(bob).buyShares(1, 20, { value: 0 })).wait();

    expect(await c.balanceOf(alice.address, 1)).to.equal(30);
    expect(await c.balanceOf(bob.address, 1)).to.equal(20);

    // owner deposits 10 ETH
    await (await c.connect(owner).depositRewards(1, { value: ethers.parseEther("10") })).wait();

    const pendingAlice = await c.pendingRewards(1, alice.address);
    const pendingBob = await c.pendingRewards(1, bob.address);

    expect(ethers.formatEther(pendingAlice)).to.equal("6.0");
    expect(ethers.formatEther(pendingBob)).to.equal("4.0");

    // alice claims
    const before = await ethers.provider.getBalance(alice.address);
    const tx = await (await c.connect(alice).claimRewards(1)).wait();
    const gas = tx.cumulativeGasUsed * tx.effectiveGasPrice;
    const after = await ethers.provider.getBalance(alice.address);

    // approx 6 ETH (minus gas)
    const diff = after - before + gas;
    expect(ethers.formatEther(diff)).to.equal("6.0");

    // transfer 10 shares alice->bob
    await (await c.connect(alice).safeTransferFrom(alice.address, bob.address, 1, 10, "0x")).wait();

    // deposit 5 ETH more
    await (await c.connect(owner).depositRewards(1, { value: ethers.parseEther("5") })).wait();

    // now alice=20, bob=30 out of sold 50; alice pending 2, bob pending 3
    expect(ethers.formatEther(await c.pendingRewards(1, alice.address))).to.equal("2.0");
    expect(ethers.formatEther(await c.pendingRewards(1, bob.address))).to.equal("3.0");
  });

  it("enforces cap & prevents oversell", async function () {
    const [owner, a, b] = await ethers.getSigners();
    const Factory = await ethers.getContractFactory("MiningRigOwnership");
    const c = await Factory.deploy("");
    await c.waitForDeployment();

    // total 5 shares, cap 3 per wallet
    await (await c.registerRig(5, 0, 3)).wait();

    await (await c.connect(a).buyShares(1, 3)).wait();
    await expect(c.connect(a).buyShares(1, 1)).to.be.revertedWith("MiningRig: cap exceeded");

    await (await c.connect(b).buyShares(1, 2)).wait();
    await expect(c.connect(b).buyShares(1, 1)).to.be.revertedWith("MiningRig: oversell");
  });
});
