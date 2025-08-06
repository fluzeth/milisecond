// SPDX-License-Identifier: MIT
// Compatible with OpenZeppelin Contracts ^5.0.0
pragma solidity ^0.8.30;

/**
 * @dev Interface of the ERC-20 standard as defined in the ERC.
 */
interface IERC20 {
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    function totalSupply() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 value) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
}

interface IERC20Metadata is IERC20 {
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

abstract contract Context {
    function _msgSender() internal view virtual returns (address) {
        return msg.sender;
    }

    function _msgData() internal view virtual returns (bytes calldata) {
        return msg.data;
    }
}

interface IERC20Errors {
    error ERC20InsufficientBalance(address sender, uint256 balance, uint256 needed);
    error ERC20InvalidSender(address sender);
    error ERC20InvalidReceiver(address receiver);
    error ERC20InsufficientAllowance(address spender, uint256 allowance, uint256 needed);
    error ERC20InvalidApprover(address approver);
    error ERC20InvalidSpender(address spender);
}

abstract contract ERC20 is Context, IERC20, IERC20Metadata, IERC20Errors {
    mapping(address account => uint256) private _balances;
    mapping(address account => mapping(address spender => uint256)) private _allowances;
    uint256 private _totalSupply;
    string private _name;
    string private _symbol;

    constructor(string memory name_, string memory symbol_) {
        _name = name_;
        _symbol = symbol_;
    }

    function name() public view virtual returns (string memory) {
        return _name;
    }

    function symbol() public view virtual returns (string memory) {
        return _symbol;
    }

    function decimals() public view virtual returns (uint8) {
        return 18;
    }

    function totalSupply() public view virtual returns (uint256) {
        return _totalSupply;
    }

    function balanceOf(address account) public view virtual returns (uint256) {
        return _balances[account];
    }

    function transfer(address to, uint256 value) public virtual returns (bool) {
        address owner = _msgSender();
        _transfer(owner, to, value);
        return true;
    }

    function allowance(address owner, address spender) public view virtual returns (uint256) {
        return _allowances[owner][spender];
    }

    function approve(address spender, uint256 value) public virtual returns (bool) {
        address owner = _msgSender();
        _approve(owner, spender, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) public virtual returns (bool) {
        address spender = _msgSender();
        _spendAllowance(from, spender, value);
        _transfer(from, to, value);
        return true;
    }

    function _transfer(address from, address to, uint256 value) internal {
        if (from == address(0)) {
            revert ERC20InvalidSender(address(0));
        }
        if (to == address(0)) {
            revert ERC20InvalidReceiver(address(0));
        }
        _update(from, to, value);
    }

    function _update(address from, address to, uint256 value) internal virtual {
        if (from == address(0)) {
            _totalSupply += value;
        } else {
            uint256 fromBalance = _balances[from];
            if (fromBalance < value) {
                revert ERC20InsufficientBalance(from, fromBalance, value);
            }
            unchecked {
                _balances[from] = fromBalance - value;
            }
        }

        if (to == address(0)) {
            unchecked {
                _totalSupply -= value;
            }
        } else {
            unchecked {
                _balances[to] += value;
            }
        }

        emit Transfer(from, to, value);
    }

    function _mint(address account, uint256 value) internal {
        if (account == address(0)) {
            revert ERC20InvalidReceiver(address(0));
        }
        _update(address(0), account, value);
    }

    function _approve(address owner, address spender, uint256 value) internal {
        _approve(owner, spender, value, true);
    }

    function _approve(address owner, address spender, uint256 value, bool emitEvent) internal virtual {
        if (owner == address(0)) {
            revert ERC20InvalidApprover(address(0));
        }
        if (spender == address(0)) {
            revert ERC20InvalidSpender(address(0));
        }
        _allowances[owner][spender] = value;
        if (emitEvent) {
            emit Approval(owner, spender, value);
        }
    }

    function _spendAllowance(address owner, address spender, uint256 value) internal virtual {
        uint256 currentAllowance = allowance(owner, spender);
        if (currentAllowance != type(uint256).max) {
            if (currentAllowance < value) {
                revert ERC20InsufficientAllowance(spender, currentAllowance, value);
            }
            unchecked {
                _approve(owner, spender, currentAllowance - value, false);
            }
        }
    }
}

contract Milisecond is ERC20 {
    // Constants
    uint256 public constant TOTAL_SUPPLY_CAP = 1_000_000_000_000 * 10**18; // 1 trillion MSEC
    uint256 public constant INITIAL_SUPPLY = 10_000_000_000 * 10**18; // 10 billion MSEC
    uint256 public constant MIN_HOLDING = 1_000_000 * 10**18; // 1 million MSEC to mint
    uint256 public constant MINTING_INTERVAL = 1 minutes; // Minting allowed every 1 minute
    uint256 public constant POOL_PER_SECOND = 1000 * 10**18; // 1000 MSEC per second
    uint256 public constant LIQUIDITY_FEE = 2; // 2% to liquidity pool
    uint256 public constant DEVELOPER_FEE = 3; // 3% to developer
    uint256 public constant FEE_DENOMINATOR = 100; // Fee denominator for percentage calculations

    // Addresses for fees (checksummed)
    address public constant LIQUIDITY_POOL = 0x195397cDD73ac2492d6C93C155BB8f37A957aB34;
    address public constant DEVELOPER = 0x2d2b7357Aaf697bFe9Bf69B7e90DE0F57666d931;

    // Minting pool state
    uint256 public lastMintedTime;
    mapping(address => uint256) public userLastMintedTime;
    uint256 public poolBalance; // Tracks available tokens in the pool
    mapping(uint256 => address[]) public mintingParticipants; // Tracks participants per minting round
    mapping(uint256 => mapping(address => bool)) public hasMintedInRound; // Tracks if user minted in a round

    // Current minting round (based on 1-minute intervals)
    function currentMintingRound() public view returns (uint256) {
        return block.timestamp / MINTING_INTERVAL;
    }

    // Events
    event TokensMinted(
        address indexed user,
        uint256 amountMinted,
        uint256 liquidityFee,
        uint256 developerFee,
        uint256 poolBalance,
        uint256 timestamp,
        uint256 round
    );

    constructor() ERC20("MILISECOND", "MSEC") {
        _mint(msg.sender, INITIAL_SUPPLY);
        lastMintedTime = block.timestamp;
    }

    // Mint tokens from the pool
    function mint() public {
        uint256 currentRound = currentMintingRound();
        require(!hasMintedInRound[currentRound][msg.sender], "Already minted in this round");
        require(balanceOf(msg.sender) >= MIN_HOLDING, "Must hold at least 1M MSEC to mint");
        require(totalSupply() < TOTAL_SUPPLY_CAP, "Total supply cap reached");

        // Update pool balance based on elapsed time
        uint256 elapsedSeconds = block.timestamp - lastMintedTime;
        uint256 newTokens = elapsedSeconds * POOL_PER_SECOND;
        if (totalSupply() + newTokens > TOTAL_SUPPLY_CAP) {
            newTokens = TOTAL_SUPPLY_CAP - totalSupply();
        }
        poolBalance += newTokens;
        lastMintedTime = block.timestamp;

        // Add user to current round participants
        if (!hasMintedInRound[currentRound][msg.sender]) {
            mintingParticipants[currentRound].push(msg.sender);
            hasMintedInRound[currentRound][msg.sender] = true;
            userLastMintedTime[msg.sender] = block.timestamp;
        }

        // Calculate tokens per participant
        uint256 participantCount = mintingParticipants[currentRound].length;
        require(participantCount > 0, "No participants in this round");
        uint256 tokensPerParticipant = poolBalance / participantCount;

        // Calculate fees
        uint256 liquidityAmount = (tokensPerParticipant * LIQUIDITY_FEE) / FEE_DENOMINATOR;
        uint256 developerAmount = (tokensPerParticipant * DEVELOPER_FEE) / FEE_DENOMINATOR;
        uint256 userAmount = tokensPerParticipant - liquidityAmount - developerAmount;

        // Check if minting exceeds total supply cap
        uint256 totalMint = userAmount + liquidityAmount + developerAmount;
        if (totalSupply() + totalMint > TOTAL_SUPPLY_CAP) {
            totalMint = TOTAL_SUPPLY_CAP - totalSupply();
            userAmount = (totalMint * (FEE_DENOMINATOR - LIQUIDITY_FEE - DEVELOPER_FEE)) / FEE_DENOMINATOR;
            liquidityAmount = (totalMint * LIQUIDITY_FEE) / FEE_DENOMINATOR;
            developerAmount = (totalMint * DEVELOPER_FEE) / FEE_DENOMINATOR;
        }

        // Mint tokens
        _mint(msg.sender, userAmount);
        _mint(LIQUIDITY_POOL, liquidityAmount);
        _mint(DEVELOPER, developerAmount);

        // Update pool balance
        poolBalance -= totalMint;

        // Emit event
        emit TokensMinted(
            msg.sender,
            userAmount,
            liquidityAmount,
            developerAmount,
            poolBalance,
            block.timestamp,
            currentRound
        );
    }

    // Get the current pool balance
    function getPoolBalance() public view returns (uint256) {
        uint256 elapsedSeconds = block.timestamp - lastMintedTime;
        uint256 newTokens = elapsedSeconds * POOL_PER_SECOND;
        uint256 availableTokens = poolBalance + newTokens;
        if (totalSupply() + availableTokens > TOTAL_SUPPLY_CAP) {
            availableTokens = TOTAL_SUPPLY_CAP - totalSupply();
        }
        return availableTokens;
    }

    // Get the number of participants in the current round
    function getParticipantCount() public view returns (uint256) {
        return mintingParticipants[currentMintingRound()].length;
    }

    // Get when the user can mint next
    function whenUserCanMint(address _user) public view returns (uint256 nextMint, uint256 waitSeconds) {
        uint256 lastMinted = userLastMintedTime[_user];
        if (lastMinted == 0) {
            return (block.timestamp, 0);
        }
        uint256 nextRoundStart = ((lastMinted / MINTING_INTERVAL) + 1) * MINTING_INTERVAL;
        if (nextRoundStart > block.timestamp) {
            return (nextRoundStart, nextRoundStart - block.timestamp);
        }
        return (block.timestamp, 0);
    }

    // Get user info
    function userInfo(address _user) public view returns (uint256[] memory) {
        uint256[] memory info = new uint256[](7);
        info[0] = totalSupply(); // Total supply
        info[1] = balanceOf(_user); // User balance
        info[2] = getPoolBalance(); // Current pool balance
        info[3] = getParticipantCount(); // Number of participants in current round
        info[4] = lastMintedTime; // Last minted time (global)
        info[5] = userLastMintedTime[_user]; // User's last minted time
        (info[6], info[7]) = whenUserCanMint(_user); // Next mint time and wait seconds
        return info;
    }
}