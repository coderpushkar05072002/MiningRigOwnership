import React, { useEffect, useState } from "react";
import { ethers } from "ethers";

const CONTRACT_ADDRESS = "REPLACE_WITH_DEPLOYED_ADDRESS"; // set after deploy
const ABI = [
  "function registerRig(uint256,uint256,uint256) external returns (uint256)",
  "function buyShares(uint256,uint256) payable",
  "function depositRewards(uint256) payable",
  "function claimRewards(uint256)",
  "function pendingRewards(uint256,address) view returns (uint256)",
  "function balanceOf(address,uint256) view returns (uint256)",
];

function App() {
  const [provider, setProvider] = useState<any>(null);
  const [signer, setSigner] = useState<any>(null);
  const [contract, setContract] = useState<any>(null);
  const [rigId, setRigId] = useState<number>(1);
  const [qty, setQty] = useState<number>(1);
  const [info, setInfo] = useState<string>("");

  useEffect(() => {
    if ((window as any).ethereum) {
      const p = new ethers.BrowserProvider((window as any).ethereum);
      setProvider(p);
    }
  }, []);

  const connect = async () => {
    await (window as any).ethereum.request({ method: "eth_requestAccounts" });
    const s = await provider.getSigner();
    setSigner(s);
    const c = new ethers.Contract(CONTRACT_ADDRESS, ABI, s);
    setContract(c);
    setInfo("Wallet connected");
  };

  const buy = async () => {
    if (!contract || !signer) return setInfo("Connect wallet first");
    // For demo we assume price is 0; if not, user should set value accordingly
    await contract.buyShares(rigId, qty, { value: 0 });
    setInfo("Bought shares (tx submitted)");
  };

  const claim = async () => {
    if (!contract) return setInfo("Connect wallet first");
    await contract.claimRewards(rigId);
    setInfo("Claim tx submitted");
  };

  const checkPending = async () => {
    if (!contract || !signer) return setInfo("Connect wallet first");
    const address = await signer.getAddress();
    const pending = await contract.pendingRewards(rigId, address);
    setInfo(`Pending: ${ethers.formatEther(pending)} ETH`);
  };

  return (
    <div style={{ maxWidth: 680, margin: "auto", padding: 20 }}>
      <h1>MiningRigOwnership — Demo UI</h1>
      <button onClick={connect}>Connect Wallet</button>

      <div style={{ marginTop: 20 }}>
        <label>Rig ID: </label>
        <input type="number" value={rigId} onChange={(e) => setRigId(Number(e.target.value))} />
      </div>

      <div style={{ marginTop: 12 }}>
        <label>Quantity: </label>
        <input type="number" value={qty} onChange={(e) => setQty(Number(e.target.value))} />
      </div>

      <div style={{ marginTop: 12 }}>
        <button onClick={buy}>Buy Shares</button>
        <button onClick={claim} style={{ marginLeft: 8 }}>Claim Rewards</button>
        <button onClick={checkPending} style={{ marginLeft: 8 }}>Check Pending</button>
      </div>

      <div style={{ marginTop: 18, color: "#333" }}>{info}</div>
    </div>
  );
}

export default App;
