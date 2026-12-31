// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

interface IRegistry {
    function vaultCount() external view returns(uint32);
    function vaultId(address) external view returns(uint32);
    function marketAt(uint32) external view returns(CoinPool);
    function issue(string calldata symbol,uint16 taxBps,bool official,uint32 duration) external returns(CoinPool p);
    function issueMode(string calldata symbol,uint16 rate,uint32 duration,uint32 modeId,address policy,bytes32 codeHash) external returns(CoinPool);
}

// X Layer: only the canonical Uniswap WOKB pairs listed here are covered.
// Their CREATE2 addresses are known even if no one has deployed the pool yet.
// No caller-supplied metadata, oracle, mutable list, or external factory call.
abstract contract XLayerPairs {
    address internal constant WOKB=0xe538905cf8410324e03A5A23C1c177a474D59b2b;
    address internal constant V2=0xDf38F24fE153761634Be942F9d859f3DBA857E95;
    address internal constant V3=0x4B2ab38DBF28D31D467aA8993f6c2585981D6804;
    bytes32 internal constant HASH2=0x96e8ac4277198ff8b6f785478aa9a39f403cb768dd02cbee326c3e7da348845f;
    bytes32 internal constant HASH3=0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;
    function pair(address coin,uint24 fee) internal pure returns(address) {
        (address a,address b)=coin<WOKB?(coin,WOKB):(WOKB,coin);
        bytes32 salt=fee==0 ? keccak256(abi.encodePacked(a,b)) : keccak256(abi.encode(a,b,fee));
        bytes32 result=keccak256(abi.encodePacked(bytes1(0xff),fee==0?V2:V3,salt,fee==0?HASH2:HASH3));
        return address(uint160(uint256(result)));
    }
}

// PP42 v11. Every primary pool has its own five-block opening schedule.
// The separate external-pool protection period only starts at graduation.
contract CoinPool is XLayerPairs {
    uint64 public openingUntil;
    bytes32 public openingHash;
    bytes32 public openingRoot;
    event OpeningCommitted(bytes32 indexed root);
    mapping(address=>bool) public openingAllowed;
    event OpeningTaxPaid(address indexed vault,uint256 tax);
    event OpeningReserved(address indexed vault);

    // Only the creator vault calls this, inside the signed issuance transaction.
    function reserveOpening(bytes32 root,bytes32 terms) external {
        if(msg.sender!=creator ||
           openingRoot!=0 || block.number+5!=openingUntil || root==0) revert Invalid();
        openingRoot=root;
        openingHash=terms;
        emit OpeningCommitted(root);
    }
    // The vault checks the ML-DSA authorization before its synchronous proof + buy.
    // The four ordered siblings are bottom-up. Slots 12..15 are never eligible.
    function proveOpening(bytes32[7] calldata proof) external onlyVault {
        uint256 index=uint256(proof[2]);
        if(openingRoot==0 || !openingActive() || proof[0]!=openingHash || index>=12) revert Invalid();
        bytes32 node=keccak256(abi.encode(block.chainid,address(this),msg.sender,proof[1],index));
        for(uint i=3;i<7;i++){
            bytes32 other=proof[i];
            node=(index&1)==0 ? keccak256(abi.encode(node,other)) : keccak256(abi.encode(other,node));
            index>>=1;
        }
        if(node!=openingRoot) revert Invalid();
        if(!openingAllowed[msg.sender]) {
            openingAllowed[msg.sender]=true;
            emit OpeningReserved(msg.sender);
        }
    }
    function openingActive() public view returns(bool){
        return block.number<openingUntil;
    }
    IRegistry public immutable factory;
    string public symbol;
    uint8 public constant decimals=18;
    uint256 public constant totalSupply=1_000_000_000 ether;
    uint256 public constant TARGET=80 ether;
    uint16 public constant PLATFORM_BPS=50;
    uint256 private constant K=16*totalSupply*TARGET;
    address public immutable platform;
    address public immutable creator;
    uint16 public immutable creatorTaxBps;
    bool public graduated;
    uint64 public protectionUntil;
    uint32 public immutable protectionDuration;
    mapping(address=>bool) public protectedPool;
    event ProtectionConfigured(uint32 duration);
    event ProtectionStarted(uint64 until);
    event ExternalTaxPaid(address indexed from,address indexed to,address indexed recipient,uint256 gross,uint256 tax);
    error ProtectedPool(address pool,uint64 until);
    event FeesPaid(address indexed vault,uint256 grossOKB,uint256 platformFee,uint256 creatorFee);
    event Graduated(uint256 cash,uint256 coins);
    uint256 public cash;
    uint256 public totalLP;
    // Only swap/add/remove change this quantity. Unsolicited transfers to
    // this contract must not change the internal price or redeemable LP.
    uint256 public inventory;
    mapping(address=>mapping(address=>uint256)) public allowance;
    event Approval(address indexed owner,address indexed spender,uint256 value);
    mapping(address=>uint256) public balanceOf;
    mapping(address=>uint256) public lp;
    event Transfer(address indexed from,address indexed to,uint256 amount);
    event Swap(address indexed vault,bool buy,uint256 amount,uint256 received);
    event Liquidity(address indexed vault,bool added,uint256 nativeAmount,uint256 coins,uint256 shares);
    event LPTransfer(address indexed from,address indexed to,uint256 amount);
    error Invalid();
    error PriceLimit();
    modifier onlyVault() {
        if(block.chainid!=196 || factory.vaultId(msg.sender)==0) revert Invalid();
        _;
    }
    constructor(IRegistry registry,string memory ticker,address treasury,address issuer,uint16 rate,uint32 duration) {
        if(block.chainid!=196 || treasury==address(0) || issuer==address(0) ||
           (rate!=0 && (rate<100 || rate>1000))) revert Invalid();
        if(duration>365 days) revert Invalid();
        // Starts on issue for all modes, including the zero-root official token.
        openingUntil=uint64(block.number+5);
        protectionDuration=duration;
        if(duration!=0) {
            protectedPool[pair(address(this),0)]=true;
            protectedPool[pair(address(this),100)]=true;
            protectedPool[pair(address(this),500)]=true;
            protectedPool[pair(address(this),3000)]=true;
            protectedPool[pair(address(this),10000)]=true;
        }
        emit ProtectionConfigured(duration);
        factory=registry;
        symbol=ticker;
        platform=treasury;
        creator=issuer;
        creatorTaxBps=rate;
        inventory=totalSupply;
        balanceOf[address(this)]=totalSupply;
        emit Transfer(address(0),address(this),totalSupply);
    }
    function protectionInfo() external view returns(uint32 duration,uint64 until,bool active) {
        return (protectionDuration,protectionUntil,block.timestamp<protectionUntil);
    }
    function poolRestricted(address account) public view returns(bool) {
        return creatorTaxBps==0 && block.timestamp<protectionUntil && protectedPool[account];
    }
    function externalTaxBps(address from,address to) external view returns(uint16) {
        return block.timestamp<protectionUntil && (protectedPool[from] || protectedPool[to]) ? creatorTaxBps : 0;
    }
    // Pre-graduation: (15 * inventory + supply) * (3 * cash + TARGET) = K.
    // Virtual terms price orders, never fund a payout. Round required reserves up.
    function _ceil(uint256 n,uint256 d) private pure returns(uint256) {
        return n==0 ? 0 : (n-1)/d+1;
    }
    function fdv() external view returns(uint256) {
        uint256 x=inventory;
        return graduated ? cash*totalSupply/x : 5*(3*cash+TARGET)*totalSupply/(15*x+totalSupply);
    }
    function _buy(uint256 input) private view returns(uint256) {
        uint256 x=inventory;
        uint256 y=cash+input;
        if(graduated) return x*input/y;
        if(y>=TARGET) {
            // The first 80 OKB pairs with 20% of supply. Excess executes at AMM price.
            return x-_ceil((totalSupply/5)*TARGET,y);
        }
        uint256 v=3*y+TARGET;
        return x-_ceil(K-totalSupply*v,15*v);
    }
    function _sell(uint256 amount) private view returns(uint256) {
        uint256 x=inventory;
        if(amount>totalSupply-x) revert Invalid();
        if(graduated) return cash*amount/(x+amount);
        uint256 v=15*(x+amount)+totalSupply;
        uint256 next=_ceil(K-TARGET*v,3*v);
        return next<cash ? cash-next : 0;
    }
    // Five inclusive samples from 999900 ppm down to zero. The final sample
    // is also the last block for a member's special opening order.
    function openingTaxPpm() public view returns(uint256) {
        if(!openingActive()) return 0;
        return (openingUntil-block.number-1)*249975;
    }
    function _openingTaxed(address vault,bool buy) private view returns(bool) {
        return buy && openingTaxPpm()!=0 && !openingAllowed[vault];
    }
    // The platform total includes the opening levy. The creator rate is unchanged.
    function feeQuoteFor(address vault,bool buy,uint256 amount) public view returns(
        uint256 received,uint256 grossOKB,uint256 platformFee,uint256 creatorFee
    ) {
        if(amount==0 || amount>type(uint128).max) revert Invalid();
        grossOKB=buy ? amount : _sell(amount);
        platformFee=grossOKB*PLATFORM_BPS/10000;
        creatorFee=grossOKB*creatorTaxBps/10000;
        uint256 net=grossOKB-platformFee-creatorFee;
        if(_openingTaxed(vault,buy)) {
            if(amount<10000) revert Invalid();
            uint256 levy=net*openingTaxPpm()/1000000;
            platformFee+=levy;
            net-=levy;
        }
        received=buy ? _buy(net) : net;
    }
    function feeQuote(bool buy,uint256 amount) public view returns(uint256,uint256,uint256,uint256) {
        return feeQuoteFor(msg.sender,buy,amount);
    }
    function quote(bool buy,uint256 amount) public view returns(uint256 received) {
        (received,,,)=feeQuote(buy,amount);
    }
    function _move(address from,address to,uint256 amount) private {
        balanceOf[from]-=amount;
        balanceOf[to]+=amount;
        emit Transfer(from,to,amount);
    }
    function _pay(address recipient,uint256 value) private {
        if(value==0) return;
        (bool ok,)=payable(recipient).call{value:value}("");
        if(!ok) revert Invalid();
    }
    function swap(bool buy,uint256 amount,uint256 minimum,bool acceptOpeningTax) external payable onlyVault returns(uint256 out) {
        if(minimum==0 || msg.value!=(buy ? amount : 0)) revert Invalid();
        uint256 gross;uint256 platformFee;uint256 creatorFee;
        (out,gross,platformFee,creatorFee)=feeQuote(buy,amount);
        // No ordinary signature or pre-authorized ticket can ever incur the levy.
        if(acceptOpeningTax!=_openingTaxed(msg.sender,buy)) revert Invalid();
        if(out<minimum) revert PriceLimit();
        if(acceptOpeningTax) emit OpeningTaxPaid(msg.sender,platformFee-gross*PLATFORM_BPS/10000);
        if(buy) {
            cash+=gross-platformFee-creatorFee;
            if(!graduated && cash>=TARGET) {
                graduated=true;
                if(protectionDuration!=0) {
                    protectionUntil=uint64(block.timestamp+protectionDuration);
                    emit ProtectionStarted(protectionUntil);
                }
                totalLP=TARGET;
                lp[address(0)]=TARGET;
                emit Graduated(TARGET,totalSupply/5);
            }
            inventory-=out;
            _move(address(this),msg.sender,out);
        } else {
            cash-=gross;
            inventory+=amount;
            _move(msg.sender,address(this),amount);
            _pay(msg.sender,out);
        }
        // Platform fees credit the governance ledger. Creator fees go to the issuer vault.
        _pay(platform,platformFee);
        _pay(creator,creatorFee);
        emit FeesPaid(msg.sender,gross,platformFee,creatorFee);
        emit Swap(msg.sender,buy,amount,out);
    }
    function previewAdd(uint256 value) public view returns(uint256 coins,uint256 shares) {
        if(!graduated) revert Invalid();
        coins=(value*inventory+cash-1)/cash;
        shares=value*totalLP/cash;
    }
    function add(uint256 maxCoins,uint256 minShares) external payable onlyVault {
        (uint256 coins,uint256 shares)=previewAdd(msg.value);
        if(minShares==0 || shares<minShares || coins>maxCoins) revert PriceLimit();
        _move(msg.sender,address(this),coins);
        inventory+=coins;
        cash+=msg.value;
        totalLP+=shares;
        lp[msg.sender]+=shares;
        emit Liquidity(msg.sender,true,msg.value,coins,shares);
    }
    function remove(uint256 shares,uint256 minCash,uint256 minCoins) external onlyVault {
        if(!graduated) revert Invalid();
        uint256 value=shares*cash/totalLP;
        uint256 coins=shares*inventory/totalLP;
        if(minCash==0 || minCoins==0 || value<minCash || coins<minCoins) revert PriceLimit();
        lp[msg.sender]-=shares;
        totalLP-=shares;
        inventory-=coins;
        cash-=value;
        _move(address(this),msg.sender,coins);
        _pay(msg.sender,value);
        emit Liquidity(msg.sender,false,value,coins,shares);
    }
    function name() external view returns(string memory) { return symbol; }
    function approve(address spender,uint256 value) external returns(bool) {
        if(!graduated || spender==address(0)) revert Invalid();
        allowance[msg.sender][spender]=value;
        emit Approval(msg.sender,spender,value);
        return true;
    }
    function _publicMove(address from,address to,uint256 amount) private {
        // Applies to both directions, including LP settlement. The sender
        // spends the gross amount. A pool-to-pool transfer is taxed once.
        if(amount!=0 && block.timestamp<protectionUntil && (protectedPool[to] || protectedPool[from])) {
            if(creatorTaxBps==0) revert ProtectedPool(protectedPool[to]?to:from,protectionUntil);
            if(balanceOf[from]<amount) revert Invalid();
            uint256 tax=amount*creatorTaxBps/10000;
            if(tax!=0) {
                _move(from,creator,tax);
                emit ExternalTaxPaid(from,to,creator,amount,tax);
                amount-=tax;
            }
        }
        _move(from,to,amount);
    }
    function transfer(address to,uint256 value) external returns(bool) {
        if(!graduated || to==address(0)) revert Invalid();
        _publicMove(msg.sender,to,value);
        return true;
    }
    function transferFrom(address from,address to,uint256 value) external returns(bool) {
        if(!graduated || from==address(0) || to==address(0)) revert Invalid();
        uint256 allowed=allowance[from][msg.sender];
        if(allowed!=type(uint256).max) {
            allowance[from][msg.sender]=allowed-value;
            emit Approval(from,msg.sender,allowed-value);
        }
        _publicMove(from,to,value);
        return true;
    }
    // A vault cannot grant a router allowance. Sending its own balance
    // requires the dedicated ML-DSA transfer action, never a ticket.
    function send(address to,uint256 amount,bool shares) external onlyVault {
        if(amount==0 || msg.sender==to || to==address(0) || ((shares || !graduated) && factory.vaultId(to)==0)) revert Invalid();
        if(shares) {
            lp[msg.sender]-=amount;
            lp[to]+=amount;
            emit LPTransfer(msg.sender,to,amount);
        } else _publicMove(msg.sender,to,amount);
    }
}

contract PublicTable {
    constructor(bytes memory data) {
        bytes memory runtime=bytes.concat(hex"00",data);
        assembly ("memory-safe") { return(add(runtime,32),mload(runtime)) }
    }
}

contract PersonalVault {
    bytes32 constant DOMAIN=keccak256("PP42/personal/mainnet/v3");
    bytes32 constant ROOT_DOMAIN=keccak256("PP42/ticket/root/v3");
    address constant ML=0x786C617965720000000000000000000000000100;
    bytes32 public immutable owner;
    uint32 public immutable number;
    IRegistry public immutable factory;
    uint256 public nonce;
    uint32 public epoch;
    bool private busy;
    enum Action { Open, Cancel, Issue, Trade, Add, Remove, Transfer, Withdraw, WalletBuy, OpenFlex, Reserved10, LaunchOfficial, IssueTimed, IssueMode, OpeningBuy, AcceptOpeningTaxBuy, IssueWithOpening }
    struct Rules {
        uint128 budget;
        uint128 cap;
        uint32 first;
        uint16 count;
        uint16 limit;
        uint64 until;
        uint128[4] amounts;
        uint128[4] minima;
        bool walletOnly;
    }
    struct Session {
        uint32 first;
        uint16 count;
        uint16 remaining;
        uint64 until;
        uint128 budget;
        uint128 left;
        uint128 cap;
        address table;
    }
    Session public session;
    bool public walletOnly;
    // payer == address(0) for the legacy fixed-amount path.
    address public payer;
    // Bound by the owner's Open / OpenFlex signature. Relayers have no discretion.
    address public saleRecipient;
    event SalePaid(uint32 indexed market,address indexed recipient,uint256 amount);
    uint128 public minBuy;
    uint128 public maxBuy;
    uint128[4] public amounts;
    uint128[4] public minima;
    mapping(uint32=>mapping(uint16=>bytes32)) public cursor;
    mapping(uint32=>mapping(uint16=>uint8)) public used;
    mapping(uint32=>mapping(uint32=>uint256)) public spent;
    mapping(uint32=>mapping(uint32=>uint256)) public sellable;
    event Signed(uint256 nonce,Action op,bytes32 digest);
    event Opened(uint32 indexed epoch,address table,uint64 until);
    event Closed(uint32 indexed epoch);
    event Consumed(uint32 indexed epoch,uint16 indexed slot,bool filled,uint256 output);
    event Withdrawn(address indexed to,uint256 amount);
    error Signature();
    error Scope();
    error Inactive();
    error Ticket();
    error Balance();
    modifier serial() {
        if(block.chainid!=196 || busy) revert Scope();
        busy=true;
        _;
        busy=false;
    }
    // The constructor argument depends only on the owner. The global short ID
    // is read after the factory increments its counter, outside CREATE2 initcode.
    constructor(bytes32 fingerprint) {
        if(block.chainid!=196 || fingerprint==0) revert Scope();
        owner=fingerprint;
        factory=IRegistry(msg.sender);
        number=factory.vaultCount();
        if(number==0) revert Scope();
    }
    receive() external payable {}
    function active() public view returns(bool) {
        return session.remaining>0 && block.number<=session.until;
    }
    function _pool(uint32 market) private view returns(CoinPool p) {
        p=factory.marketAt(market);
        if(address(p)==address(0)) revert Scope();
    }
    function submit(uint256 seq,uint64 deadline,Action op,bytes calldata args,
                    bytes calldata pk,bytes calldata sig) external payable serial {
        if(op!=Action.WalletBuy && op!=Action.OpeningBuy && op!=Action.AcceptOpeningTaxBuy && msg.value!=0) revert Balance();
        if(block.number>deadline || seq!=nonce || pk.length!=1952 ||
           sig.length!=3309 || keccak256(pk)!=owner) revert Signature();
        bytes32 digest=keccak256(abi.encode(DOMAIN,block.chainid,address(this),owner,seq,deadline,op,keccak256(args)));
        (bool ok,bytes memory out)=ML.staticcall(abi.encodePacked(pk,sig,digest));
        if(!ok || out.length!=32 || abi.decode(out,(uint256))!=1) revert Signature();
        nonce++;
        emit Signed(seq,op,digest);
        if(op==Action.Open || op==Action.OpenFlex) {
            _open(args,op==Action.OpenFlex);
        } else if(op==Action.Cancel) {
            _close();
        } else if(op==Action.IssueMode) {
            (string memory symbol,uint16 rate,uint32 duration,uint32 modeId,address policy,bytes32 h)=
                abi.decode(args,(string,uint16,uint32,uint32,address,bytes32));
            if(keccak256(args)!=keccak256(abi.encode(symbol,rate,duration,modeId,policy,h))) revert Scope();
            factory.issueMode(symbol,rate,duration,modeId,policy,h);
        } else if(op==Action.Issue) {
            (string memory symbol,uint16 taxBps)=abi.decode(args,(string,uint16));
            if(keccak256(args)!=keccak256(abi.encode(symbol,taxBps))) revert Scope();
            factory.issue(symbol,taxBps,false,30 days);
        } else if(op==Action.IssueTimed) {
            (string memory symbol,uint16 rate,uint32 duration)=abi.decode(args,(string,uint16,uint32));
            if(keccak256(args)!=keccak256(abi.encode(symbol,rate,duration))) revert Scope();
            factory.issue(symbol,rate,false,duration);
        } else if(op==Action.LaunchOfficial || op==Action.IssueWithOpening) {
            bool official=op==Action.LaunchOfficial;
            // Both have the same first three fields. Op 16 additionally signs the
            // exact expected pool. A concurrent launch invalidates the entire issue.
            (string memory symbol,uint16 rate,bytes32 root)=abi.decode(args,(string,uint16,bytes32));
            CoinPool pool=factory.issue(symbol,rate,official,30 days);
            bytes32 terms=keccak256(args);
            if(terms!=keccak256(official ? abi.encode(symbol,rate,root) : abi.encode(symbol,rate,root,pool))) revert Scope();
            if(root!=0) pool.reserveOpening(root,terms);
        } else if(op==Action.Withdraw) {
            (address payable to,uint256 value)=abi.decode(args,(address,uint256));
            if(value==0 || value>address(this).balance || to==address(0) || to==address(this)) revert Balance();
            if(session.remaining>0) _close();
            (bool paid,)=to.call{value:value}("");
            if(!paid) revert Balance();
            emit Withdrawn(to,value);
        } else {
            (uint32 m,address pool)=abi.decode(args,(uint32,address));
            CoinPool p=_pool(m);
            if(address(p)!=pool) revert Scope();
            if(op==Action.OpeningBuy || op==Action.WalletBuy || op==Action.AcceptOpeningTaxBuy) {
                (,,uint256 amount,uint256 minimum)=abi.decode(args,(uint32,address,uint256,uint256));
                if(op==Action.OpeningBuy) {
                    if(args.length!=352) revert Scope();
                    p.proveOpening(abi.decode(args[128:],(bytes32[7])));
                }
                if(amount==0 || msg.value!=amount) revert Balance();
                p.swap{value:amount}(true,amount,minimum,op==Action.AcceptOpeningTaxBuy);
            } else if(op==Action.Trade) {
                (,,bool buy,uint256 amount,uint256 minimum)=abi.decode(args,(uint32,address,bool,uint256,uint256));
                if(args.length!=(buy ? 160 : 192)) revert Scope();
                if(!buy) _reduce(m,amount);
                uint256 net=p.swap{value:buy ? amount : 0}(buy,amount,minimum,false);
                if(!buy) _paySale(m,abi.decode(args[160:],(address)),net);
            } else if(op==Action.Add) {
                (,,uint256 value,uint256 maxCoins,uint256 minShares)=abi.decode(args,(uint32,address,uint256,uint256,uint256));
                (uint256 coins,)=p.previewAdd(value);
                _reduce(m,coins);
                p.add{value:value}(maxCoins,minShares);
            } else if(op==Action.Remove) {
                (,,uint256 shares,uint256 minCash,uint256 minCoins)=abi.decode(args,(uint32,address,uint256,uint256,uint256));
                p.remove(shares,minCash,minCoins);
            } else if(op==Action.Transfer) {
                (,,address to,uint256 amount,bool shares)=abi.decode(args,(uint32,address,address,uint256,bool));
                if(!shares) _reduce(m,amount);
                p.send(to,amount,shares);
            } else revert Scope();
        }
    }
    // Forward exactly the pool's net output, never the vault balance, creator fees
    // or existing deposits. The outer serial lock covers the receiver call.
    function _paySale(uint32 m,address to,uint256 net) private {
        if(to==address(0) || to==address(this)) revert Scope();
        (bool paid,)=to.call{value:net}("");
        if(!paid) revert Balance();
        emit SalePaid(m,to,net);
    }
    function _reduce(uint32 m,uint256 amount) private {
        uint256 before=sellable[epoch][m];
        sellable[epoch][m]=before>amount ? before-amount : 0;
    }
    function _close() private {
        session.remaining=0;
        emit Closed(epoch);
    }
    function _open(bytes calldata args,bool flexible) private {
        Rules memory r;
        bytes memory table;
        address source;
        address recipient;
        uint128 lo;
        uint128 hi;
        // Both actions begin with the same 15 static Rules words, table
        // offset and recipient. Flex adds two static bounds before the table.
        (r,table,recipient)=abi.decode(args,(Rules,bytes,address));
        uint256 head=flexible ? 608 : 544;
        // The table consists of whole words only. Require the canonical ABI
        // offset and an exact end, without copying and re-encoding it again.
        if(uint256(bytes32(args[480:512]))!=head || args.length!=head+32+table.length) revert Scope();
        if(flexible) {
            source=recipient;
            (lo,hi)=abi.decode(args[544:608],(uint128,uint128));
            if(!r.walletOnly || lo==0 || hi<lo || hi>r.cap) revert Scope();
        }
        if(recipient==address(0) || recipient==address(this)) revert Scope();
        saleRecipient=recipient;
        payer=source;
        minBuy=lo;
        maxBuy=hi;
        if(active() || r.budget==0 || r.cap==0 || r.cap>r.budget ||
           r.first==0 || r.first>type(uint32).max-63 || r.count==0 || r.count>64 ||
           r.limit==0 || r.limit>256 || r.until<=block.number || r.until>block.number+3600 ||
           table.length!=uint256(r.count)*4*32) revert Scope();
        for(uint i;i<4;i++) {
            if(r.amounts[i]==0 || r.minima[i]==0 || (!flexible && i<2 && r.amounts[i]>r.cap)) revert Scope();
        }
        epoch++;
        walletOnly=r.walletOnly;
        amounts=r.amounts;
        minima=r.minima;
        address a=address(new PublicTable(table));
        session=Session(r.first,r.count,r.limit,r.until,r.budget,r.budget,r.cap,a);
        emit Opened(epoch,a,r.until);
    }
    // Record: vault id (4), epoch (4), slot (2), release (32).
    function redeem(bytes calldata record) external payable serial returns(bool fill) {
        return _redeem(record,false,0);
    }
    // The payer supplies exactly the flexible order amount as msg.value.
    // The hash record allows one execution of the previously signed policy.
    function redeemFlex(bytes calldata record,uint128 minOut) external payable serial returns(bool fill) {
        if(payer==address(0) || msg.sender!=payer || minOut==0 ||
           msg.value<minBuy || msg.value>maxBuy) revert Scope();
        return _redeem(record,true,minOut);
    }
    function _redeem(bytes calldata record,bool flexible,uint128 minOut) private returns(bool fill) {
        Session storage s=session;
        if(!active()) revert Inactive();
        if(record.length!=42 || uint32(bytes4(record[:4]))!=number ||
           uint32(bytes4(record[4:8]))!=epoch) revert Ticket();
        uint16 slot=uint16(bytes2(record[8:10]));
        bytes32 key=bytes32(record[10:42]);
        if(slot>=s.count*4 || key==0 || used[epoch][slot]>=16) revert Ticket();
        bytes32 expected=cursor[epoch][slot];
        bytes32 proof=keccak256(abi.encodePacked(key));
        if(expected==0) {
            address table=s.table;
            uint offset=1+32*uint(slot);
            assembly ("memory-safe") {
                extcodecopy(table,0,offset,32)
                expected := mload(0)
            }
            proof=keccak256(abi.encode(ROOT_DOMAIN,block.chainid,address(factory),address(this),epoch,slot,proof));
        }
        if(proof!=expected) revert Ticket();
        uint32 m=s.first+uint32(slot/4);
        CoinPool p=_pool(m);
        cursor[epoch][slot]=key;
        used[epoch][slot]++;
        s.remaining--;
        uint preset=slot%4;
        bool buy=preset<2;
        if(flexible!=(buy && payer!=address(0))) revert Scope();
        uint128 amount=amounts[preset];
        uint256 minimum=minima[preset];
        if(flexible) {
            // msg.value already bounded by uint128 maxBuy in redeemFlex.
            amount=uint128(msg.value);
            uint256 priceFloor=(uint256(amount)*minima[0]-1)/amounts[0]+1;
            minimum=minOut>priceFloor ? minOut : priceFloor;
        }
        // A signed wallet-only buy requires the exact native value from the caller.
        // No earlier balance or sale proceeds may substitute for this payment.
        if(msg.value!=(buy && walletOnly ? amount : 0)) revert Balance();
        fill=(buy || amount<=p.balanceOf(address(this))) && p.quote(buy,amount)>=minimum;
        if(buy) {
            fill=fill && amount<=address(this).balance && amount<=s.left && spent[epoch][m]+amount<=s.cap;
        } else {
            fill=fill && amount<=sellable[epoch][m] && amount<=p.balanceOf(address(this));
        }
        // On a failed attached payment the outer call reverts and returns all value.
        // The submitted ticket remains live until consumption, cancellation or expiry.
        if(!fill && msg.value!=0) revert Balance();
        uint256 output;
        if(fill) {
            output=p.swap{value:buy ? amount : 0}(buy,amount,minimum,false);
            if(buy) {
                spent[epoch][m]+=amount;
                s.left-=amount;
                sellable[epoch][m]+=output;
            } else {
                sellable[epoch][m]-=amount;
                _paySale(m,saleRecipient,output);
            }
        }
        emit Consumed(epoch,slot,fill,output);
        if(s.remaining==0) emit Closed(epoch);
    }
}

// Created once by the factory constructor. Separating pool creation keeps
// the factory runtime under the code-size limit without an upgrade key.
contract PoolBuilder {
    address public immutable registry;
    constructor(){registry=msg.sender;}
    function build(string calldata symbol,address treasury,address issuer,uint16 rate,uint32 duration) external returns(CoinPool){
        if(msg.sender!=registry) revert CoinPool.Invalid();
        return new CoinPool(IRegistry(registry),symbol,treasury,issuer,rate,duration);
    }
}

interface IMode {
    function name() external view returns(string memory);
    function allowed(address issuer,string calldata symbol,uint16 taxBps,uint32 duration) external view returns(bool);
}

// Optional read-only admission policy. It can never build or replace a pool.
contract FixedTerms is IMode {
    string public name;
    uint16 public immutable requiredTaxBps;
    constructor(string memory label,uint16 rate) {
        bytes memory b=bytes(label);
        require(b.length>=2 && b.length<=24 && (rate==0 || (rate>=100 && rate<=1000)));
        for(uint i;i<b.length;++i) require(b[i]>=0x20 && b[i]<=0x7e);
        name=label;
        requiredTaxBps=rate;
    }
    function allowed(address,string calldata,uint16 rate,uint32) external view returns(bool) {
        return rate==requiredTaxBps;
    }
}

// Distinct ML-DSA-65 approvals. No owner EOA, proxy, delegatecall or general call executor.
// Only registered markets can credit the fee ledger. The balance is not user collateral.
contract Governance {
    error Denied();
    error BadProposal();
    error NotReady();
    address constant ML=0x786C617965720000000000000000000000000100;
    bytes32 constant DOMAIN=keccak256("PP42/governance/7");
    Launchpad public factory;
    bytes32[3] public governors;
    bool public configured;
    uint64 public epoch;
    uint256 public totalFees;
    uint256 public totalWithdrawn;
    mapping(bytes32=>uint256) public nonces;
    struct Mode { address policy; bytes32 codeHash; bool enabled; }
    uint32 public modeCount;
    mapping(uint32=>Mode) public modes;
    mapping(address=>bool) private installed;
    mapping(uint32=>bool) public hidden;
    address public successor;
    bytes32 public successorHash;
    // Directory only. No gateway can call into a user's vault or charge users here.
    address public serviceGateway;
    bytes32 public serviceHash;
    struct Proposal {
        uint8 kind;
        bytes data;
        bytes32 proposer;
        bytes32 seconder;
        uint64 generation;
        uint64 eta;
        uint64 expires;
        bool done;
    }
    uint256 public proposalCount;
    mapping(uint256=>Proposal) public proposals;
    // A new change cancels older queued changes to the same switch or pointer.
    mapping(uint256=>uint256) private invalidThrough;
    bool private entered;
    event Configured(bytes32 indexed b,bytes32 indexed c);
    event Authorized(bytes32 indexed signer,uint256 nonce,uint8 action,bytes32 digest);
    event Credited(address indexed market,uint256 amount);
    event Withdrawn(address indexed to,uint256 amount);
    event Proposed(uint256 indexed id,uint8 kind,bytes32 indexed proposer);
    event Seconded(uint256 indexed id,bytes32 indexed signer,uint64 eta);
    event Cancelled(uint256 indexed id,bytes32 indexed signer);
    event Executed(uint256 indexed id);
    event PolicyCreated(address indexed policy,bytes32 codeHash);
    event ModeChanged(uint32 indexed modeId,address policy,bytes32 codeHash,bool enabled);
    event DirectoryChanged(uint8 indexed kind,address target,bytes32 codeHash);
    event KeyChanged(uint8 indexed slot,bytes32 fingerprint);
    event Visibility(uint32 indexed market,bool hidden);
    modifier serial(){
        if(entered || block.chainid!=196) revert Denied();
        entered=true;
        _;
        entered=false;
    }
    constructor(bytes32 first){
        factory=Launchpad(msg.sender);
        governors[0]=first;
        modeCount=1;
        modes[1].enabled=true;
    }
    receive() external payable {
        if(factory.marketId(msg.sender)==0 || msg.value==0) revert Denied();
        totalFees+=msg.value;
        emit Credited(msg.sender,msg.value);
    }
    function _member(bytes32 k) private view returns(bool){
        return k!=0 && (k==governors[0] || k==governors[1] || k==governors[2]);
    }
    function _fresh(bytes32 k) private view {
        if(k==0 || _member(k)) revert Denied();
    }
    function authorize(uint256 seq,uint64 deadline,uint8 action,bytes calldata args,
                       bytes calldata pk,bytes calldata sig) external serial {
        bytes32 signer=keccak256(pk);
        if(block.number>deadline || pk.length!=1952 || sig.length!=3309 || seq!=nonces[signer]) revert Denied();
        bytes32 digest=keccak256(abi.encode(DOMAIN,block.chainid,address(this),signer,seq,deadline,action,keccak256(args)));
        (bool ok,bytes memory out)=ML.staticcall(abi.encodePacked(pk,sig,digest));
        if(!ok || out.length!=32 || abi.decode(out,(uint256))!=1) revert Denied();
        nonces[signer]=seq+1;
        emit Authorized(signer,seq,action,digest);
        if(action==0){
            if(configured || signer!=governors[0] || args.length!=64) revert Denied();
            (bytes32 b,bytes32 c)=abi.decode(args,(bytes32,bytes32));
            _fresh(b); governors[1]=b;
            _fresh(c); governors[2]=c;
            configured=true;
            epoch=1;
            emit Configured(b,c);
            return;
        }
        if(!configured || factory.marketCount()==0) revert Denied();
        if(action==2){
            // The original, deployment-approved ML-DSA key alone controls earned fees.
            // Neither the EVM relayer nor a replacement for seat 0 inherits this right.
            if(signer!=factory.issuanceAdmin() || args.length!=64) revert Denied();
            (address payable to,uint256 amount)=abi.decode(args,(address,uint256));
            if(to==address(0) || to==address(this) || amount==0 || amount>totalFees-totalWithdrawn) revert Denied();
            totalWithdrawn+=amount;
            (bool paid,)=to.call{value:amount}("");
            if(!paid) revert Denied();
            emit Withdrawn(to,amount);
            return;
        }
        if(!_member(signer)) revert Denied();
        if(action==1){
            if(args.length!=0) revert Denied();
            invalidThrough[0]=proposalCount;
            factory.setIssuance(false);
        } else if(action==3){
            (uint8 kind,bytes memory data)=abi.decode(args,(uint8,bytes));
            if(keccak256(args)!=keccak256(abi.encode(kind,data))) revert BadProposal();
            _validate(kind,data);
            uint256 i=++proposalCount;
            proposals[i]=Proposal(kind,data,signer,0,epoch,0,uint64(block.timestamp+7 days),false);
            emit Proposed(i,kind,signer);
        } else if(action==4 || action==5){
            if(args.length!=32) revert Denied();
            uint256 i=abi.decode(args,(uint256));
            Proposal storage p=_pending(i);
            if(action==5){
                // Two other governors can rotate an unavailable or retired key.
                if(p.kind==4 && governors[abi.decode(p.data,(uint8))]==signer) revert Denied();
                p.done=true;
                emit Cancelled(i,signer);
            } else {
                if(signer==p.proposer || p.seconder!=0) revert Denied();
                if(!instant(p.kind)) _validate(p.kind,p.data);
                p.seconder=signer;
                p.eta=uint64(block.timestamp+delay(p.kind));
                p.expires=p.eta+7 days;
                emit Seconded(i,signer,p.eta);
                // Approval and execution succeed or revert as one state transition.
                if(instant(p.kind)) _execute(i,p);
            }
        } else if(action==6){
            (string memory label,uint16 rate)=abi.decode(args,(string,uint16));
            if(keccak256(args)!=keccak256(abi.encode(label,rate))) revert Denied();
            address policy=address(new FixedTerms(label,rate));
            emit PolicyCreated(policy,policy.codehash);
        } else revert Denied();
    }
    function _topic(uint8 k,bytes memory d) private pure returns(uint256) {
        return (k==2 || k==7) ? (uint256(k)<<32)|uint256(abi.decode(d,(uint32))) : uint256(k);
    }
    function obsolete(uint256 id) public view returns(bool) {
        Proposal storage p=proposals[id];
        return p.generation!=epoch || (p.kind!=1 && id<=invalidThrough[_topic(p.kind,p.data)]);
    }
    function _pending(uint256 id) private view returns(Proposal storage p){
        p=proposals[id];
        if(p.done || obsolete(id) || p.proposer==0 || block.timestamp>p.expires) revert BadProposal();
    }
    function instant(uint8 kind) public pure returns(bool){
        return kind==1 || kind==2 || kind==5 || kind==6;
    }
    function delay(uint8 kind) public pure returns(uint64){
        if(kind==0 || kind==7 || instant(kind)) return 0;
        if(kind==4) return 7 days;
        revert BadProposal(); // kind 3 retired. No mechanism to replace the fee owner.
    }
    function _validate(uint8 k,bytes memory data) private view {
        if(k==0){
            if(data.length!=0 || factory.issuanceEnabled()) revert BadProposal();
        } else if(k==1 || k==5 || k==6){
            if(data.length!=64) revert BadProposal();
            (address target,bytes32 h)=abi.decode(data,(address,bytes32));
            if(k==6 && target==address(0) && h==0 && serviceGateway!=address(0)) return;
            if(target.code.length==0 || target.codehash!=h || target==address(this) || target==address(factory)) revert BadProposal();
            if(k==1){
                if(modeCount>=32 || installed[target]) revert BadProposal();
                uint n=bytes(IMode(target).name{gas:50000}()).length;
                if(n<2 || n>96) revert BadProposal();
                // Prove this method has a bool return value without granting it authority.
                IMode(target).allowed{gas:100000}(address(factory),"PP42",0,30 days);
            }
        } else if(k==2 || k==7){
            if(data.length!=64) revert BadProposal();
            (uint32 i,bool b)=abi.decode(data,(uint32,bool));
            if(i==0 || (k==2 ? (i>modeCount || modes[i].enabled==b) :
               (i>factory.marketCount() || hidden[i]==b))) revert BadProposal();
        } else if(k==4){
            if(data.length!=64) revert BadProposal();
            (uint8 slot,bytes32 fresh)=abi.decode(data,(uint8,bytes32));
            if(slot>2) revert BadProposal();
            _fresh(fresh);
        } else revert BadProposal();
    }
    function execute(uint256 id) external serial {
        Proposal storage p=_pending(id);
        if(instant(p.kind)) revert BadProposal();
        _execute(id,p);
    }
    function _execute(uint256 id,Proposal storage p) private {
        if(p.seconder==0 || block.timestamp<p.eta) revert NotReady();
        uint8 k=p.kind;
        bytes memory d=p.data;
        _validate(k,d);
        p.done=true;
        if(k!=1) invalidThrough[_topic(k,d)]=proposalCount;
        if(k==0){
            factory.setIssuance(true);
        } else if(k==1 || k==5 || k==6){
            (address addr,bytes32 h)=abi.decode(d,(address,bytes32));
            if(k==1){
                installed[addr]=true;
                modes[++modeCount]=Mode(addr,h,true);
                emit ModeChanged(modeCount,addr,h,true);
            } else {
                if(k==5){ successor=addr; successorHash=h; }
                else { serviceGateway=addr; serviceHash=h; }
                emit DirectoryChanged(k,addr,h);
            }
        } else if(k==2 || k==7){
            (uint32 i,bool b)=abi.decode(d,(uint32,bool));
            if(k==2){
                Mode storage m=modes[i];
                m.enabled=b;
                emit ModeChanged(i,m.policy,m.codeHash,b);
            } else {
                hidden[i]=b;
                emit Visibility(i,b);
            }
        } else {
            (uint8 index,bytes32 fresh)=abi.decode(d,(uint8,bytes32));
            governors[index]=fresh;
            epoch++;
            emit KeyChanged(index,fresh);
        }
        emit Executed(id);
    }
}

contract Launchpad {
    Governance public governance;
    mapping(address=>uint32) public marketId;
    mapping(uint32=>uint32) public marketMode;
    event ModeUsed(uint32 indexed market,uint32 indexed modeId,address policy,bytes32 codeHash);
    PoolBuilder public poolBuilder;
    mapping(bytes32=>PersonalVault) public vaultOf;
    mapping(uint32=>PersonalVault) public vaultAt;
    mapping(address=>uint32) public vaultId;
    mapping(uint32=>CoinPool) public marketAt;
    mapping(string=>CoinPool) public ticker;
    uint32 public vaultCount;
    uint32 public marketCount;
    event Created(bytes32 indexed owner,address indexed vault,uint32 number);
    event Registered(bytes32 indexed owner,address indexed vault,uint32 number,bytes32 submissionHash);
    event Issued(uint32 indexed market,address indexed pool,address indexed issuer,string symbol);
    event Skipped(uint256 offset);
    error Invalid();
    error InvalidOpen();
    // Written once in the constructor. Gas payers and deployers have no special rights.
    bytes32 public issuanceAdmin;
    bool public issuanceEnabled;
    event IssuanceChanged(bytes32 indexed admin,bool enabled);
    error NotIssuanceAdmin();
    error FirstLaunch();
    error IssuanceClosed();
    error Unchanged();
    error DeploymentApproval();
    event DeploymentApproved(bytes32 indexed admin,bytes32 digest,uint64 deadline);
    constructor(bytes32 admin,uint64 deadline,bytes memory pk,bytes memory sig) {
        if(block.chainid!=196 || admin==bytes32(0)) revert Invalid();
        if(block.number>deadline || pk.length!=1952 || sig.length!=3309 ||
           keccak256(pk)!=admin) revert DeploymentApproval();
        // Last 5472 bytes are canonical ABI arguments, fixed by the required key/signature lengths.
        bytes32 initHash;
        bytes32 argsHash;
        assembly ("memory-safe") {
            let base := mload(0x40)
            let n := sub(codesize(),5472)
            codecopy(base,0,n)
            initHash := keccak256(base,n)
            codecopy(base,n,5472)
            argsHash := keccak256(base,5472)
        }
        if(argsHash!=keccak256(abi.encode(admin,deadline,pk,sig))) revert DeploymentApproval();
        bytes32 digest=keccak256(abi.encode(keccak256("PP42/deploy/mainnet/v3"),block.chainid,
            msg.sender,address(this),initHash,admin,deadline));
        (bool ok,bytes memory result)=address(0x786C617965720000000000000000000000000100).staticcall(abi.encodePacked(pk,sig,digest));
        if(!ok || result.length!=32 || abi.decode(result,(uint256))!=1) revert DeploymentApproval();
        poolBuilder=new PoolBuilder();
        governance=new Governance(admin);
        issuanceAdmin=admin;
        emit DeploymentApproved(admin,digest,deadline);
    }

    // A is fixed for first issuance and fee withdrawal. Subsequent changes require the governance contract.
    function setIssuance(bool enabled) external {
        if(block.chainid!=196 || msg.sender!=address(governance) || msg.sender==address(0))
            revert NotIssuanceAdmin();
        if(enabled==issuanceEnabled) revert Unchanged();
        if(marketCount==0) revert FirstLaunch();
        issuanceEnabled=enabled;
        emit IssuanceChanged(issuanceAdmin,enabled);
    }

    function predictVault(bytes32 owner) public view returns(address) {
        if(owner==0) revert Invalid();
        bytes32 initHash=keccak256(abi.encodePacked(type(PersonalVault).creationCode,abi.encode(owner)));
        return address(uint160(uint256(keccak256(abi.encodePacked(hex"ff",address(this),owner,initHash)))));
    }

    function create(bytes32 owner) public returns(PersonalVault v) {
        if(block.chainid!=196 || owner==0 || address(vaultOf[owner])!=address(0)) revert Invalid();
        uint32 number=++vaultCount;
        v=new PersonalVault{salt:owner}(owner);
        if(v.number()!=number || v.owner()!=owner || address(v.factory())!=address(this)) revert Invalid();
        vaultOf[owner]=v;
        vaultAt[number]=v;
        vaultId[address(v)]=number;
        emit Created(owner,address(v),number);
    }

    // No opaque external call. Decode and re-encode the only admissible action.
    // A prefetched empty vault at this owner's CREATE2 address is also acceptable.
    function register(bytes32 owner,bytes calldata openData) external returns(PersonalVault vault) {
        if(block.chainid!=196 || openData.length<4 || bytes4(openData[:4])!=PersonalVault.submit.selector)
            revert InvalidOpen();
        (uint256 seq,uint64 deadline,PersonalVault.Action op,bytes memory args,bytes memory pk,bytes memory sig)=
            abi.decode(openData[4:],(uint256,uint64,PersonalVault.Action,bytes,bytes,bytes));
        if(seq!=0 || (op!=PersonalVault.Action.Open && op!=PersonalVault.Action.OpenFlex) ||
           keccak256(pk)!=owner ||
           keccak256(openData)!=keccak256(abi.encodeCall(PersonalVault.submit,(seq,deadline,op,args,pk,sig))))
            revert InvalidOpen();
        // _open checks the full canonical ABI for each of the two variants.
        // The fixed-size Rules prefix is common to both.
        PersonalVault.Rules memory r=abi.decode(args,(PersonalVault.Rules));
        if(!r.walletOnly) revert InvalidOpen();
        vault=vaultOf[owner];
        if(address(vault)==address(0)) vault=create(owner);
        if(address(vault)!=predictVault(owner) || vault.nonce()!=0 || vault.epoch()!=0) revert InvalidOpen();
        vault.submit(0,deadline,op,args,pk,sig);
        if(!vault.active() || !vault.walletOnly() || vault.epoch()!=1 || vault.nonce()!=1) revert InvalidOpen();
        emit Registered(owner,address(vault),vault.number(),keccak256(openData));
    }

    function issue(string calldata symbol,uint16 taxBps,bool official,uint32 duration) external returns(CoinPool p) {
        if(official) {
            if(marketCount!=0 || msg.sender!=address(vaultOf[issuanceAdmin]) || !governance.configured()) revert FirstLaunch();
        } else if(!issuanceEnabled) revert IssuanceClosed();
        (,,bool enabled)=governance.modes(1);
        if(!enabled) revert IssuanceClosed();
        p=_issue(symbol,taxBps,duration,1);
        emit ModeUsed(marketCount,1,address(0),0);
        if(official){
            issuanceEnabled=true;
            emit IssuanceChanged(issuanceAdmin,true);
        }
    }
    function issueMode(string calldata symbol,uint16 taxBps,uint32 duration,uint32 modeId,address policy,bytes32 h) external returns(CoinPool p){
        if(!issuanceEnabled || modeId<2) revert IssuanceClosed();
        (address module,bytes32 pinned,bool enabled)=governance.modes(modeId);
        if(!enabled || policy!=module || h!=pinned || policy.codehash!=h ||
           !IMode(policy).allowed{gas:100000}(msg.sender,symbol,taxBps,duration)) revert Invalid();
        p=_issue(symbol,taxBps,duration,modeId);
        emit ModeUsed(marketCount,modeId,policy,h);
    }
    function _issue(string calldata symbol,uint16 taxBps,uint32 duration,uint32 modeId) private returns(CoinPool p) {
        bytes memory b=bytes(symbol);
        if(block.chainid!=196 || vaultId[msg.sender]==0 || b.length<2 ||
           b.length>8 || address(ticker[symbol])!=address(0)) revert Invalid();
        for(uint i;i<b.length;i++)
            if(!(b[i]>="A" && b[i]<="Z") && !(i>0 && b[i]>="0" && b[i]<="9")) revert Invalid();
        p=poolBuilder.build(symbol,address(governance),msg.sender,taxBps,duration);
        ticker[symbol]=p;
        marketAt[++marketCount]=p;
        marketMode[marketCount]=modeId;
        marketId[address(p)]=marketCount;
        emit Issued(marketCount,address(p),msg.sender,symbol);
    }
    function batch(bytes calldata records) external {
        if(block.chainid!=196 || records.length==0 || records.length%42!=0 || records.length>42*64) revert Invalid();
        for(uint i;i<records.length;i+=42) {
            PersonalVault v=vaultAt[uint32(bytes4(records[i:i+4]))];
            if(address(v)==address(0)) { emit Skipped(i); continue; }
            try v.redeem(records[i:i+42]) returns(bool) {} catch { emit Skipped(i); }
        }
    }
}
