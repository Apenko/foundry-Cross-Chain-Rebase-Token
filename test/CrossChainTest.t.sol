// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {RebaseToken} from "../src/RebaseToken.sol";
import {RebaseTokenPool} from "../src/RebaseTokenPool.sol";
import {Vault} from "../src/Vault.sol";
import {IRebaseToken} from "../src/interfaces/IRebaseToken.sol";
import {CCIPLocalSimulatorFork} from "@chainlink-local/src/ccip/CCIPLocalSimulatorFork.sol";
import {Register} from "@chainlink-local/src/ccip/Register.sol";
import {IERC20} from "@openzeppelin/contracts@5.3.0/token/ERC20/IERC20.sol";
import {RegistryModuleOwnerCustom} from "@ccip/contracts/tokenAdminRegistry/RegistryModuleOwnerCustom.sol";
import {TokenAdminRegistry} from "@ccip/contracts/tokenAdminRegistry/TokenAdminRegistry.sol";
import {TokenPool} from "@ccip/contracts/pools/TokenPool.sol";
import {RateLimiter} from "@ccip/contracts/libraries/RateLimiter.sol";
import {Client} from "@ccip/contracts/libraries/Client.sol";
import {IRouterClient} from "@ccip/contracts/interfaces/IRouterClient.sol";

contract CrossChainTest is Test {
    address owner = makeAddr("owner");
    address user = makeAddr("user");
    uint256 sepoliaFork;
    uint256 arbSepoliaFork;
    uint256 SEND_VALUE = 1e5;

    CCIPLocalSimulatorFork ccipLocalSimulatorFork;

    RebaseToken sepoliaToken;
    RebaseToken arbSepoliaToken;

    Vault vault;

    RebaseTokenPool sepoliaPool;
    RebaseTokenPool arbSepoliaPool;

    Register.NetworkDetails sepoliaNetworkDetails;
    Register.NetworkDetails arbSepoliaNetworkDetails;

    function setUp() public {
        sepoliaFork = vm.createSelectFork("sepolia");
        arbSepoliaFork = vm.createFork("arb-sepolia");

        ccipLocalSimulatorFork = new CCIPLocalSimulatorFork();
        vm.makePersistent(address(ccipLocalSimulatorFork));

        // 1. Deploy and configure on sepolia
        sepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(block.chainid);
        vm.startPrank(owner);
        sepoliaToken = new RebaseToken();
        vault = new Vault(IRebaseToken(address(sepoliaToken)));
        sepoliaPool = new RebaseTokenPool(
            IERC20(address(sepoliaToken)),
            address(0),
            sepoliaNetworkDetails.rmnProxyAddress,
            sepoliaNetworkDetails.routerAddress
        );
        sepoliaToken.grantMintAndBurnRole(address(vault));
        sepoliaToken.grantMintAndBurnRole(address(sepoliaPool));
        RegistryModuleOwnerCustom(sepoliaNetworkDetails.registryModuleOwnerCustomAddress)
            .registerAdminViaOwner(address(sepoliaToken));

        TokenAdminRegistry(sepoliaNetworkDetails.tokenAdminRegistryAddress).acceptAdminRole(address(sepoliaToken));
        TokenAdminRegistry(sepoliaNetworkDetails.tokenAdminRegistryAddress)
            .setPool(address(sepoliaToken), address(sepoliaPool));
        vm.stopPrank();

        // 2. Deploy and configure on Arbitrum sepolia
        vm.selectFork(arbSepoliaFork);
        arbSepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(block.chainid);
        vm.startPrank(owner);
        arbSepoliaToken = new RebaseToken();
        arbSepoliaPool = new RebaseTokenPool(
            IERC20(address(arbSepoliaToken)),
            address(0),
            arbSepoliaNetworkDetails.rmnProxyAddress,
            arbSepoliaNetworkDetails.routerAddress
        );
        arbSepoliaToken.grantMintAndBurnRole(address(arbSepoliaPool));
        RegistryModuleOwnerCustom(arbSepoliaNetworkDetails.registryModuleOwnerCustomAddress)
            .registerAdminViaOwner(address(arbSepoliaToken));

        TokenAdminRegistry(arbSepoliaNetworkDetails.tokenAdminRegistryAddress).acceptAdminRole(address(arbSepoliaToken));
        TokenAdminRegistry(arbSepoliaNetworkDetails.tokenAdminRegistryAddress)
            .setPool(address(arbSepoliaToken), address(arbSepoliaPool));
        vm.stopPrank();

        configureTokenPool(
            sepoliaFork,
            address(sepoliaPool),
            arbSepoliaNetworkDetails.chainSelector,
            address(arbSepoliaPool),
            address(arbSepoliaToken)
        );
        configureTokenPool(
            arbSepoliaFork,
            address(arbSepoliaPool),
            sepoliaNetworkDetails.chainSelector,
            address(sepoliaPool),
            address(sepoliaToken)
        );
    }

    function configureTokenPool(
        uint256 fork,
        address localPool,
        uint64 remoteChainSelector,
        address remotePool,
        address remoteTokenAddress
    ) public {
        vm.selectFork(fork);
        vm.prank(owner);
        bytes[] memory remotePoolAddresses = new bytes[](1);
        remotePoolAddresses[0] = abi.encode(remotePool);
        TokenPool.ChainUpdate[] memory chainsToAdd = new TokenPool.ChainUpdate[](1);
        // struct ChainUpdate {
        //     uint64 remoteChainSelector; // Remote chain selector.
        //     bytes[] remotePoolAddresses; // Address of the remote pool, ABI encoded in the case of a remote EVM chain.
        //     bytes remoteTokenAddress; // Address of the remote token, ABI encoded in the case of a remote EVM chain.
        //     RateLimiter.Config outboundRateLimiterConfig; // Outbound rate limited config, meaning the rate limits for all of the onRamps for the given chain.
        //     RateLimiter.Config inboundRateLimiterConfig; // Inbound rate limited config, meaning the rate limits for all of the offRamps for the given chain.
        // }
        chainsToAdd[0] = TokenPool.ChainUpdate({
            remoteChainSelector: remoteChainSelector,
            remotePoolAddresses: remotePoolAddresses,
            remoteTokenAddress: abi.encode(remoteTokenAddress),
            outboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0}),
            inboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0})
        });
        TokenPool(localPool).applyChainUpdates(new uint64[](0), chainsToAdd);
    }

    function bridgeTokens(
        uint256 amountToBridge,
        uint256 localFork,
        uint256 remoteFork,
        Register.NetworkDetails memory localNetworkDetails,
        Register.NetworkDetails memory remoteNetworkDetails,
        RebaseToken localToken,
        RebaseToken remoteToken
    ) public {
        vm.selectFork(localFork);
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: address(localToken), amount: amountToBridge});
        Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
            receiver: abi.encode(user),
            data: "",
            tokenAmounts: tokenAmounts,
            feeToken: localNetworkDetails.linkAddress,
            extraArgs: Client._argsToBytes(
                Client.GenericExtraArgsV2({gasLimit: 500_000, allowOutOfOrderExecution: false})
            )
        });
        uint256 fee =
            IRouterClient(localNetworkDetails.routerAddress).getFee(remoteNetworkDetails.chainSelector, message);
        ccipLocalSimulatorFork.requestLinkFromFaucet(user, fee);
        vm.prank(user);
        IERC20(localNetworkDetails.linkAddress).approve(localNetworkDetails.routerAddress, fee);
        vm.prank(user);
        IERC20(address(localToken)).approve(localNetworkDetails.routerAddress, amountToBridge);
        uint256 localBalanceBefore = localToken.balanceOf(user);
        vm.prank(user);
        IRouterClient(localNetworkDetails.routerAddress).ccipSend(remoteNetworkDetails.chainSelector, message);
        uint256 localBalanceAfter = localToken.balanceOf(user);
        assertEq(localBalanceAfter, localBalanceBefore - amountToBridge);
        
        vm.selectFork(remoteFork);
        vm.warp(block.timestamp + 20 minutes);
        uint256 remoteBalanceBefore = remoteToken.balanceOf(user);
        ccipLocalSimulatorFork.switchChainAndRouteMessage(remoteFork);
        uint256 remoteBalanceAfter = remoteToken.balanceOf(user);
        assertEq(remoteBalanceAfter, remoteBalanceBefore + amountToBridge);
    }

    function testBridgeAllTokens() public {
        vm.selectFork(sepoliaFork);
        vm.deal(user, SEND_VALUE);
        vm.prank(user);
        Vault(payable(address(vault))).deposit{value: SEND_VALUE}();
        assertEq(sepoliaToken.balanceOf(user), SEND_VALUE);
        bridgeTokens(
            SEND_VALUE,
            sepoliaFork,
            arbSepoliaFork,
            sepoliaNetworkDetails,
            arbSepoliaNetworkDetails,
            sepoliaToken,
            arbSepoliaToken
        );

        vm.selectFork(arbSepoliaFork);
        vm.warp(block.timestamp + 20 minutes);
        bridgeTokens(
            arbSepoliaToken.balanceOf(user),
            arbSepoliaFork,
            sepoliaFork,
            arbSepoliaNetworkDetails,
            sepoliaNetworkDetails,
            arbSepoliaToken,
            sepoliaToken
        );
    }
}

// contract CrossChainTest is Test {
//     address public owner = makeAddr("owner");
//     address alice = makeAddr("alice");
//     CCIPLocalSimulatorFork public ccipLocalSimulatorFork;
//     uint256 public SEND_VALUE = 1e5;

//     uint256 sepoliaFork;
//     uint256 arbSepoliaFork;

//     RebaseToken destRebaseToken;
//     RebaseToken sourceRebaseToken;

//     RebaseTokenPool destPool;
//     RebaseTokenPool sourcePool;

//     TokenAdminRegistry tokenAdminRegistrySepolia;
//     TokenAdminRegistry tokenAdminRegistryarbSepolia;

//     Register.NetworkDetails sepoliaNetworkDetails;
//     Register.NetworkDetails arbSepoliaNetworkDetails;

//     RegistryModuleOwnerCustom registryModuleOwnerCustomSepolia;
//     RegistryModuleOwnerCustom registryModuleOwnerCustomarbSepolia;

//     Vault vault;

//     // SourceDeployer sourceDeployer;

//     function setUp() public {

//         // sourceDeployer = new SourceDeployer();

//         // 1. Setup the Sepolia and arb forks
//         sepoliaFork = vm.createSelectFork("sepolia");
//         arbSepoliaFork = vm.createFork("arb-sepolia");

//         //NOTE: what does this do?
//         ccipLocalSimulatorFork = new CCIPLocalSimulatorFork();
//         vm.makePersistent(address(ccipLocalSimulatorFork));

//         // 2. Deploy and configure on the source chain: Sepolia
//         //sepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(block.chainid);
//         //(sourceRebaseToken, sourcePool, vault) = sourceDeployer.run(owner);
//         sepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(block.chainid);
//         vm.startPrank(owner);
//         sourceRebaseToken = new RebaseToken();
//         console.log("source rebase token address");
//         console.log(address(sourceRebaseToken));
//         console.log("Deploying token pool on Sepolia");
//         sourcePool = new RebaseTokenPool(
//             IERC20(address(sourceRebaseToken)),
//             address(0),
//             sepoliaNetworkDetails.rmnProxyAddress,
//             sepoliaNetworkDetails.routerAddress
//         );
//         // deploy the vault
//         vault = new Vault(IRebaseToken(address(sourceRebaseToken)));
//         // add rewards to the vault
//         vm.deal(address(vault), 1e18);
//         // Set pool on the token contract for permissions on Sepolia
//         sourceRebaseToken.grantMintAndBurnRole(address(sourcePool));
//         sourceRebaseToken.grantMintAndBurnRole(address(vault));
//         // Claim role on Sepolia
//         registryModuleOwnerCustomSepolia =
//             RegistryModuleOwnerCustom(sepoliaNetworkDetails.registryModuleOwnerCustomAddress);
//         registryModuleOwnerCustomSepolia.registerAdminViaOwner(address(sourceRebaseToken));
//         // Accept role on Sepolia
//         tokenAdminRegistrySepolia = TokenAdminRegistry(sepoliaNetworkDetails.tokenAdminRegistryAddress);
//         tokenAdminRegistrySepolia.acceptAdminRole(address(sourceRebaseToken));
//         // Link token to pool in the token admin registry on Sepolia
//         tokenAdminRegistrySepolia.setPool(address(sourceRebaseToken), address(sourcePool));
//         vm.stopPrank();

//         // 3. Deploy and configure on the destination chain: Arbitrum
//         // Deploy the token contract on Arbitrum
//         vm.selectFork(arbSepoliaFork);
//         vm.startPrank(owner);
//         console.log("Deploying token on Arbitrum");
//         arbSepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(block.chainid);
//         destRebaseToken = new RebaseToken();
//         console.log("dest rebase token address");
//         console.log(address(destRebaseToken));
//         // Deploy the token pool on Arbitrum
//         console.log("Deploying token pool on Arbitrum");
//         destPool = new RebaseTokenPool(
//             IERC20(address(destRebaseToken)),
//             address(0),
//             arbSepoliaNetworkDetails.rmnProxyAddress,
//             arbSepoliaNetworkDetails.routerAddress
//         );
//         // Set pool on the token contract for permissions on Arbitrum
//         destRebaseToken.grantMintAndBurnRole(address(destPool));
//         // Claim role on Arbitrum
//         registryModuleOwnerCustomarbSepolia =
//             RegistryModuleOwnerCustom(arbSepoliaNetworkDetails.registryModuleOwnerCustomAddress);
//         registryModuleOwnerCustomarbSepolia.registerAdminViaOwner(address(destRebaseToken));
//         // Accept role on Arbitrum
//         tokenAdminRegistryarbSepolia = TokenAdminRegistry(arbSepoliaNetworkDetails.tokenAdminRegistryAddress);
//         tokenAdminRegistryarbSepolia.acceptAdminRole(address(destRebaseToken));
//         // Link token to pool in the token admin registry on Arbitrum
//         tokenAdminRegistryarbSepolia.setPool(address(destRebaseToken), address(destPool));
//         vm.stopPrank();
//     }

//     function configureTokenPool(
//         uint256 fork,
//         TokenPool localPool,
//         TokenPool remotePool,
//         IRebaseToken remoteToken,
//         Register.NetworkDetails memory remoteNetworkDetails
//     ) public {
//         vm.selectFork(fork);
//         vm.startPrank(owner);
//         TokenPool.ChainUpdate[] memory chains = new TokenPool.ChainUpdate[](1);
//         bytes[] memory remotePoolAddresses = new bytes[](1);
//         remotePoolAddresses[0] = abi.encode(address(remotePool));
//         chains[0] = TokenPool.ChainUpdate({
//             remoteChainSelector: remoteNetworkDetails.chainSelector,
//             remotePoolAddresses: remotePoolAddresses,
//             remoteTokenAddress: abi.encode(address(remoteToken)),
//             outboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0}),
//             inboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0})
//         });
//         uint64[] memory remoteChainSelectorsToRemove = new uint64[](0);
//         localPool.applyChainUpdates(remoteChainSelectorsToRemove, chains);
//         vm.stopPrank();
//     }

//     function bridgeTokens(
//         uint256 amountToBridge,
//         uint256 localFork,
//         uint256 remoteFork,
//         Register.NetworkDetails memory localNetworkDetails,
//         Register.NetworkDetails memory remoteNetworkDetails,
//         RebaseToken localToken,
//         RebaseToken remoteToken
//     ) public {
//         // Create the message to send tokens cross-chain
//         vm.selectFork(localFork);
//         vm.startPrank(alice);
//         Client.EVMTokenAmount[] memory tokenToSendDetails = new Client.EVMTokenAmount[](1);
//         Client.EVMTokenAmount memory tokenAmount =
//             Client.EVMTokenAmount({token: address(localToken), amount: amountToBridge});
//         tokenToSendDetails[0] = tokenAmount;
//         // Approve the router to burn tokens on users behalf
//         IERC20(address(localToken)).approve(localNetworkDetails.routerAddress, amountToBridge);

//         Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
//             receiver: abi.encode(alice), // we need to encode the address to bytes
//             data: "", // We don't need any data for this example
//             tokenAmounts: tokenToSendDetails, // this needs to be of type EVMTokenAmount[] as you could send multiple tokens
//             extraArgs: "", // We don't need any extra args for this example
//             feeToken: localNetworkDetails.linkAddress // The token used to pay for the fee
//         });
//         // Get and approve the fees
//         vm.stopPrank();
//         // Give the user the fee amount of LINK
//         ccipLocalSimulatorFork.requestLinkFromFaucet(
//             alice, IRouterClient(localNetworkDetails.routerAddress).getFee(remoteNetworkDetails.chainSelector, message)
//         );
//         vm.startPrank(alice);
//         IERC20(localNetworkDetails.linkAddress).approve(
//             localNetworkDetails.routerAddress,
//             IRouterClient(localNetworkDetails.routerAddress).getFee(remoteNetworkDetails.chainSelector, message)
//         ); // Approve the fee
//         // log the values before bridging
//         uint256 balanceBeforeBridge = IERC20(address(localToken)).balanceOf(alice);
//         console.log("Local balance before bridge: %d", balanceBeforeBridge);

//         IRouterClient(localNetworkDetails.routerAddress).ccipSend(remoteNetworkDetails.chainSelector, message); // Send the message
//         uint256 sourceBalanceAfterBridge = IERC20(address(localToken)).balanceOf(alice);
//         console.log("Local balance after bridge: %d", sourceBalanceAfterBridge);
//         assertEq(sourceBalanceAfterBridge, balanceBeforeBridge - amountToBridge);
//         vm.stopPrank();

//         vm.selectFork(remoteFork);
//         // Pretend it takes 15 minutes to bridge the tokens
//         vm.warp(block.timestamp + 900);
//         // get initial balance on Arbitrum
//         uint256 initialArbBalance = IERC20(address(remoteToken)).balanceOf(alice);
//         console.log("Remote balance before bridge: %d", initialArbBalance);
//         vm.selectFork(localFork); // in the latest version of chainlink-local, it assumes you are currently on the local fork before calling switchChainAndRouteMessage
//         ccipLocalSimulatorFork.switchChainAndRouteMessage(remoteFork);

//         console.log("Remote user interest rate: %d", remoteToken.getUserInterestRate(alice));
//         uint256 destBalance = IERC20(address(remoteToken)).balanceOf(alice);
//         console.log("Remote balance after bridge: %d", destBalance);
//         assertEq(destBalance, initialArbBalance + amountToBridge);
//     }

//     function testBridgeAllTokens() public {
//         configureTokenPool(
//             sepoliaFork, sourcePool, destPool, IRebaseToken(address(destRebaseToken)), arbSepoliaNetworkDetails
//         );
//         configureTokenPool(
//             arbSepoliaFork, destPool, sourcePool, IRebaseToken(address(sourceRebaseToken)), sepoliaNetworkDetails
//         );
//         // We are working on the source chain (Sepolia)
//         vm.selectFork(sepoliaFork);
//         // Pretend a user is interacting with the protocol
//         // Give the user some ETH
//         vm.deal(alice, SEND_VALUE);
//         vm.startPrank(alice);
//         // Deposit to the vault and receive tokens
//         Vault(payable(address(vault))).deposit{value: SEND_VALUE}();
//         // bridge the tokens
//         console.log("Bridging %d tokens", SEND_VALUE);
//         uint256 startBalance = IERC20(address(sourceRebaseToken)).balanceOf(alice);
//         assertEq(startBalance, SEND_VALUE);
//         vm.stopPrank();
//         // bridge ALL TOKENS to the destination chain
//         bridgeTokens(
//             SEND_VALUE,
//             sepoliaFork,
//             arbSepoliaFork,
//             sepoliaNetworkDetails,
//             arbSepoliaNetworkDetails,
//             sourceRebaseToken,
//             destRebaseToken
//         );
//     }
// }

