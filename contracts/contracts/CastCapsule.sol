// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

interface IRenderer {
    struct TimeLeft {
        string year;
        string day;
        string hour;
        string minute;
        string second;
    }
    function GetMetadata(
        TimeLeft memory timeLeft,
        string memory contractName,
        string memory buriedTokenId,
        address burier,
        address buriedTokenAddress,
        string memory digUpDate,
        string memory tokenId
    ) external view returns (string memory);
}

contract CastCapsule is ERC721, Ownable, IERC721Receiver {
    error InvalidCapsuleOperation(bool isCapsuleBuried);
    error NotOwner();
    error SupplyMaxMet();
    error QueryForNonexistentToken();
    error CastAlreadyDugUp();
    error TokenAlreadyUsed();
    error UserMaxMet();

    mapping(uint256 => BuriedCast) tokenIdToCast;
    mapping(address => uint) public castDigupCount;

    mapping(uint => bool) public tokenIdsToDigs;

    event TokenBuried(address burier, uint256 tokenId, uint256 buriedTokenId);
    event TokenDugUp(address digger, uint256 tokenId, uint256 buriedTokenId);

    struct BuriedCast {
        uint256 buriedTokenId;
        address burier;
        bool useItemUri;
        bool isDugUp;
    }

    uint256 public digUpDate = 0;
    uint256 public maxDeposits = 5000;
    uint256 public depositLimit = 3;

    address public RendererAddress = 0x2f02a1a0E5E88e12FE2F6cF2300d4E28E5974167;
    address constant CastCollectibleAddress =
        0xc011Ec7Ca575D4f0a2eDA595107aB104c7Af7A09;

    uint256 public tokenSupply = 0;

    constructor() ERC721("Cast Capsule", "CC") Ownable(msg.sender) {}

    function bury() external onlyOwner {
        if (digUpDate != 0) revert InvalidCapsuleOperation(digUpDate != 0);
        // 1 year
        digUpDate = block.timestamp + 365 days;
    }

    function onERC721Received(
        address operator,
        address from,
        uint256 tokenId,
        bytes calldata data
    ) external override returns (bytes4) {
        // msg.sender is contract address
        // operator is the entity who called safetransferfrom
        // from is previous owner of nft (which will also be the operator in most circumstances, unless the operator has some approval)
        // will mint to previous owner
        _placeNFTInCapsule(msg.sender, tokenId, from);
        return IERC721Receiver.onERC721Received.selector;
    }

    function _placeNFTInCapsule(
        address nftAddress,
        uint256 castTokenId,
        address mintToAddress
    ) internal {
        require(digUpDate > 0, "Capsule already buried");
        require(nftAddress == CastCollectibleAddress, "Needs to be a Cast");

        uint256 tokenId = _nextTokenId();
        // bury capsule for 10 years
        BuriedCast memory capsule = BuriedCast(
            castTokenId,
            mintToAddress,
            false,
            false
        );
        tokenIdToCast[tokenId] = capsule;

        // mint token
        _safeMint(mintToAddress, tokenId);
    }

    function _nextTokenId() internal returns (uint256) {
        tokenSupply++;
        return tokenSupply;
    }

    function _exists(uint256 tokenId) internal view returns (bool) {
        return tokenId > 0 && tokenId <= tokenSupply;
    }

    // Each NFT can be used to dig up ANY cast 1 year after deposit
    function digUpNFTWithNft(uint256 idToDig, uint256 idToUse) external {
        // either not time, or not buried
        if (block.timestamp < digUpDate || digUpDate == 0)
            revert InvalidCapsuleOperation(digUpDate != 0);

        if (tokenIdsToDigs[idToUse]) revert TokenAlreadyUsed();

        if (_ownerOf(idToUse) != _msgSender()) revert NotOwner();

        tokenIdsToDigs[idToUse] = true;

        _digUpNft(idToDig, true);
    }

    // The public can dig up 1 per address 1 week after dig up date
    function digUpNFTPublic(uint256 idToDig) external {
        // either not time, or not buried
        if (block.timestamp < digUpDate + 1 weeks || digUpDate == 0)
            revert InvalidCapsuleOperation(digUpDate != 0);

        _digUpNft(idToDig, false);
    }

    function _digUpNft(uint256 idToDig, bool ignoreCastDigCount) internal {
        // can't dig up nothing
        if (!_exists(idToDig)) revert QueryForNonexistentToken();

        BuriedCast memory castToDigUp = tokenIdToCast[idToDig];

        if (castToDigUp.isDugUp) revert CastAlreadyDugUp();

        if (!ignoreCastDigCount) {
            // can only dig up 1 in the public dig
            if (castDigupCount[_msgSender()] >= 1) revert UserMaxMet();

            castDigupCount[_msgSender()]++;
        }

        ERC721(CastCollectibleAddress).safeTransferFrom(
            address(this),
            _msgSender(),
            castToDigUp.buriedTokenId
        );

        // set dug up
        tokenIdToCast[idToDig].isDugUp = true;

        emit TokenDugUp(_msgSender(), idToDig, castToDigUp.buriedTokenId);
    }

    function tokenURI(
        uint256 tokenId
    ) public view virtual override returns (string memory) {
        if (!_exists(tokenId)) revert QueryForNonexistentToken();

        BuriedCast storage cast = tokenIdToCast[tokenId];

        if (cast.useItemUri) {
            return ERC721(CastCollectibleAddress).tokenURI(cast.buriedTokenId);
        }

        TokenURIInfo memory tokenIdInfo;
        tokenIdInfo.buriedContractName = capsule.is721 ? "ERC721 " : "ERC1155 ";

        try IERC721Metadata(capsule.buriedTokenAddress).name() returns (
            string memory name
        ) {
            tokenIdInfo.buriedContractName = name;
        } catch (bytes memory) {}

        ITimeCapsuleUri.TimeLeft memory timeLeft = getTimeLeft();

        tokenIdInfo.tokenIdString = _toString(tokenId);
        tokenIdInfo.buriedTokenIdString = _toString(capsule.buriedTokenId);
        string memory metadata = ITimeCapsuleUri(TimeCapsuleUriAddress)
            .GetMetadata(
                timeLeft,
                tokenIdInfo.buriedContractName,
                tokenIdInfo.buriedTokenIdString,
                capsule.burier,
                capsule.buriedTokenAddress,
                _toString(digUpDate),
                tokenIdInfo.tokenIdString
            );
        return metadata;
    }

    function updateRenderer(address newAddress) external onlyOwner {
        if (digUpDate != 0) revert InvalidCapsuleOperation(digUpDate != 0);

        RendererAddress = newAddress;
    }

    function setUseCachedTokenUri(
        uint256 tokenId,
        bool useItemTokenUri
    ) external {
        require(ownerOf(tokenId) == _msgSender(), "Not owner");
        idsToCasts[tokenId].useItemUri = useItemTokenUri;
    }

    function getTimeLeft() public view returns (IRenderer.TimeLeft memory) {
        IRenderer.TimeLeft memory timeLeft;

        if (digUpDate < block.timestamp) {
            timeLeft.year = "0";
            timeLeft.day = "0";
            timeLeft.hour = "0";
            timeLeft.minute = "0";
            timeLeft.second = "0";
            return timeLeft;
        }

        uint256 timestamp = digUpDate - block.timestamp;

        uint256 yearsLeft = timestamp / 31536000;

        // calculate ticks left after years
        timestamp = timestamp - (yearsLeft * 31536000);

        uint256 daysLeft = timestamp / 86400;

        // calculate ticks left after days
        timestamp = timestamp - (daysLeft * 86400);

        uint256 hoursLeft = timestamp / 3600;

        // calculate ticks left after hours
        timestamp = timestamp - (hoursLeft * 3600);

        uint256 minutesLeft = timestamp / 60;

        // calculate ticks left after minutes
        timestamp = timestamp - (minutesLeft * 60);

        timeLeft.year = _toString(yearsLeft);
        timeLeft.day = _toString(daysLeft);
        timeLeft.hour = _toString(hoursLeft);
        timeLeft.minute = _toString(minutesLeft);
        timeLeft.second = _toString(timestamp);

        return timeLeft;
    }

    // =============================================================
    //                            IERC165
    // =============================================================

    /**
     * @dev Returns true if this contract implements the interface defined by
     * `interfaceId`. See the corresponding
     * [EIP section](https://eips.ethereum.org/EIPS/eip-165#how-interfaces-are-identified)
     * to learn more about how these ids are created.
     *
     * This function call must use less than 30000 gas.
     */
    function supportsInterface(
        bytes4 interfaceId
    ) public view virtual override returns (bool) {
        // The interface IDs are constants representing the first 4 bytes
        // of the XOR of all function selectors in the interface.
        // See: [ERC165](https://eips.ethereum.org/EIPS/eip-165)
        // (e.g. `bytes4(i.functionA.selector ^ i.functionB.selector ^ ...)`)
        return
            interfaceId == 0x01ffc9a7 || // ERC165 interface ID for ERC165.
            interfaceId == 0x80ac58cd || // ERC165 interface ID for ERC721.
            interfaceId == 0x5b5e139f || // ERC165 interface ID for ERC721Metadata.
            interfaceId == 0x150b7a02; // ERC721 TokenReceiver
    }
}
